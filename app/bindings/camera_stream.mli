(** The in-app viewfinder's camera (architecture §5, 4d): [getUserMedia] on the
    back or front camera, shown in a [<video>], [ImageCapture.takePhoto] and a
    frame of the [<video>]. Which still the shutter takes is the caller's
    choice. *)

type t
(** A live [MediaStream]. *)

type facing = Back | Front

val start : ?facing:facing -> unit -> (t, Cap_error.t) result Fut.t
(** [navigator.mediaDevices.getUserMedia] for video only, preferring the
    [facing] camera (default [Back]: [facingMode: "environment"]) and the
    largest frame it offers (ideal 4096 × 3072), asking for [zoom] (Chromium may
    expose the capability only then). No camera, no [mediaDevices] (an insecure
    origin) or the permission refused is [Error (Rejected _)] with the
    [DOMException]'s name as [code] (["NotAllowedError"], ["NotFoundError"],
    ["NotSupportedError"]). *)

val attach : t -> Brr.El.t -> unit
(** Shows the stream in a [<video>] element: sets [srcObject], [muted],
    [playsInline] and calls [play()] (a rejection of its promise is dropped: a
    paused preview is not an error). *)

val stop : t -> unit
(** Stops every track: the camera light goes off. Idempotent. *)

val live : t -> bool
(** The stream's video track is still running ([readyState] ["live"]): false
    after {!stop}, or once the system ended it (another app took the camera). *)

val has_image_capture : unit -> bool
(** [ImageCapture] exists (Chrome, Android WebView). *)

val take_photo : t -> (Brr.Blob.t, Cap_error.t) result Fut.t
(** [new ImageCapture(track).takePhoto()] on the stream's video track: a JPEG at
    the sensor's photo resolution, which may carry the camera's EXIF
    (orientation, date) but no GPS. Without [ImageCapture] or a video track, or
    when [takePhoto] rejects, [Error (Rejected _)] with the [DOMException]'s
    name as [code]. *)

val frame : Brr.El.t -> quality:float -> (Brr.Blob.t, Cap_error.t) result Fut.t
(** The [<video>]'s current frame at its intrinsic size, drawn on a canvas and
    encoded as JPEG at [quality] (no EXIF). A video with no frame yet
    ([videoWidth] 0) is [Error (Unexpected "videoWidth")]. *)

(** {1 Zoom and focus}

    Standard [MediaStreamTrack] constraints on the stream's video track, given
    as numbers and points: which lens or sensor does the work is the browser's
    business. *)

type zoom_capability = {min : float; max : float; step : float}
(** [getCapabilities().zoom]; [step] is [0.] when the browser gives none. *)

val zoom_capability : t -> zoom_capability option
(** [None] when the track has no [zoom] capability (a front camera, a WebView
    without it) or no [getCapabilities]. *)

val zoom : t -> float option
(** [getSettings().zoom]: the track's current zoom, when it has one. *)

val focus_modes : t -> string list
(** [getCapabilities().focusMode] (["continuous"], ["single-shot"], ["manual"],
    ...), [[]] when absent. *)

val points_of_interest : unit -> bool
(** [getSupportedConstraints().pointsOfInterest]. *)

val set_zoom : t -> float -> (unit, Cap_error.t) result Fut.t
(** [applyConstraints({advanced: [{zoom}]})]. A rejection (an
    [OverconstrainedError], a stopped track) is [Error (Rejected _)]. *)

val focus_at :
  t ->
  x:float ->
  y:float ->
  single_shot:bool ->
  (unit, Cap_error.t) result Fut.t
(** [applyConstraints({advanced: [{pointsOfInterest: [{x, y}]}]})], with
    [focusMode: "single-shot"] when [single_shot]. [x] and [y] are in the frame,
    normalised to [[0, 1]]. Errors as {!set_zoom}. *)

val focus_continuous : t -> (unit, Cap_error.t) result Fut.t
(** [applyConstraints({advanced: [{focusMode: "continuous"}]})]. Errors as
    {!set_zoom}. *)

type frame_size = {w : int; h : int}

val frame_size : Brr.El.t -> frame_size option
(** A [<video>]'s intrinsic frame size ([videoWidth] × [videoHeight]); [None]
    before its first frame. *)

(** 4d's pinch-to-zoom and tap-to-focus on the live preview, the pure side. The
    browser does the zooming and the focusing: the screen only hands it a number
    ([zoom]) or a point ([pointsOfInterest]) through standard
    [applyConstraints], from what the track's [getCapabilities] exposes; no lens
    or other hardware is ever chosen here. *)

(** {1 Zoom} *)

type range = {min : float; max : float; step : float}
(** The track's zoom capability; [step] [0.] is continuous. *)

val range : min:float -> max:float -> step:float -> range option
(** The capability as usable: [None] unless [min] and [max] are finite and
    [0 < min < max] (a fixed zoom is no zoom). A [step] that is not finite and
    positive becomes [0.]. *)

val snap : range -> float -> float
(** Clamped to [[min, max]] and rounded to the nearest [min + k·step] ([step]
    [0.]: no rounding), then clamped again: [max] is reachable even when
    [max − min] is not a multiple of [step]. A nan is [min]. *)

val pinch : range -> start:float -> d0:float -> d:float -> float
(** The zoom for two fingers [d] apart that were [d0] apart when the zoom was
    [start]: {!snap} of [start · d / d0]. [d0 ≤ 0] or [d < 0] is {!snap}
    [start]. *)

val label : float -> string
(** The pill's text: one decimal, French comma, then [×]: [2.34] is ["2,3×"],
    [1.] is ["1,0×"]. *)

val shows_label : range -> zoom:float -> pinching:bool -> bool
(** The pill is up while two fingers pinch, or while [zoom] is more than [0.01]
    above [min]. *)

(** At most one [applyConstraints] for the zoom in flight; while it runs only
    the latest target waits. *)
type sender = Idle | Sending of {next : float option}

val send : sender -> float -> sender * float option
(** A new target: [Idle] sends it now ([Sending {next = None}], [Some z]);
    [Sending _] keeps it as [next], replacing an older one, and sends nothing.
*)

val sent : sender -> sender * float option
(** The call in flight settled (resolved or rejected): a waiting target is sent
    now ([Sending {next = None}], [Some z]); none left is [Idle], [None]. [Idle]
    stays [Idle], [None]. *)

(** {1 Tap to focus} *)

val tap_slop_px : float
(** [10.] CSS px: a finger's jitter, as 5e's tap. *)

val tap_ms : float
(** [500.] ms: longer is a hold, not a tap. *)

val is_tap : dx:float -> dy:float -> ms:float -> bool
(** One finger lifted within {!tap_slop_px} (Euclidean, inclusive) of where it
    went down and before {!tap_ms} (strictly). The caller drops the candidate as
    soon as a second finger touches. *)

type point = {x : float; y : float}

val point :
  w:float ->
  h:float ->
  video_w:float ->
  video_h:float ->
  x:float ->
  y:float ->
  point option
(** A tap at [(x, y)] in a [w] × [h] box showing a [video_w] × [video_h] frame
    with [object-fit: cover] (scaled to cover the box, centred, the overflow
    cropped), as a point of the frame normalised to [[0, 1]] (clamped). [None]
    when any of the four sizes is not positive. *)

type focus =
  | Single_shot of {then_continuous : bool}
      (** [focusMode: "single-shot"] with the point, and back to ["continuous"]
          after {!refocus_ms} when the track offers it *)
  | Points_only
      (** the point alone: the track focuses continuously, with no single-shot
          mode *)

val focus : modes:string list -> points:bool -> focus option
(** What a tap does, from [getCapabilities().focusMode] ([modes]) and whether
    the browser supports [pointsOfInterest] ([points]): [None] (a tap does
    nothing) without [points], or when [modes] has neither ["single-shot"] nor
    ["continuous"]. Other modes (["manual"], ["none"]) are ignored. *)

val refocus_ms : int
(** [3000] ms: long enough for the single-shot focus to settle and the photo to
    be taken. *)

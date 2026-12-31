(** 4d's pinch-to-zoom and tap-to-focus on the live [<video>], imperative:
    pointer events on the video call the track's standard constraints
    ({!Herbier_bindings.Camera_stream.set_zoom}, [focus_at]) with what
    {!Herbier_ui_model.Camera_touch} computes. Two fingers set the zoom from the
    zoom when they touched, scaled by their distance; at most one zoom request
    is in flight, the latest target waiting. A pill « 2,3× » shows while
    pinching or zoomed. A tap (one finger,
    {!Herbier_ui_model.Camera_touch.is_tap}, no second finger meanwhile) focuses
    at that point of the frame and draws a brief ring there. A camera without
    the zoom capability gets no pinch and no pill, one without focus control no
    tap; a rejected request is logged and ignored. *)

type t = {
  layer : Brr.El.t;
      (** the pill and the ring, over the video, not taking pointer events *)
  set_camera : Herbier_bindings.Camera_stream.t option -> unit;
      (** the stream now shown ([None]: stopped); a new stream starts from its
          own zoom (the reset after a flip or a reopening) *)
  bindings : Rb.binding list;
}

val v : video:Brr.El.t -> t

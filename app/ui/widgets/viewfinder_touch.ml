module Model = Herbier_ui_model.Camera_touch
module Camera_stream = Herbier_bindings.Camera_stream
module Cap_error = Herbier_bindings.Cap_error
open Brr

type t = {
  layer : El.t;
  set_camera : Camera_stream.t option -> unit;
  bindings : Rb.binding list;
}

type camera = {
  stream : Camera_stream.t;
  range : Model.range option;
  focus : Model.focus option;
}

let cls c = At.class' (Jstr.v c)
let ring_ms = 700
let stuck_ms = 2000

(* Rejections are expected (an OverconstrainedError, a track stopped by a
   flip): the preview just stays as it is. *)
let ignored what = function
  | Ok () -> ()
  | Error e ->
      Console.(warn [str ("viewfinder: " ^ what); str (Cap_error.to_string e)])

let v ~video =
  let pill = El.span ~at:[cls "viewfinder-touch__zoom"; cls "is-hidden"] [] in
  let ring = El.span ~at:[cls "viewfinder-touch__focus"] [] in
  let layer = El.div ~at:[cls "viewfinder-touch"] [pill; ring] in
  (* style: the stream, the gesture's state and the timers, owned by the
     pointer listeners, the promise callbacks and the timers below.
     [generation] changes with the stream, so an answer for an old one is
     dropped; [request] numbers the zoom requests, so each settles once. *)
  let camera = ref None and generation = ref 0 and request = ref 0 in
  let zoom = ref 1. and sender = ref Model.Idle in
  let pointers : (int * (float * float)) list ref = ref [] in
  let pinch = ref None and press = ref None in
  let refocus = ref None and ring_timer = ref None in
  let stop_timer r =
    Option.iter G.stop_timer !r;
    r := None
  in
  let show_pill () =
    match !camera with
    | Some {range = Some r; _} ->
        El.set_children pill [El.txt' (Model.label !zoom)];
        El.set_class (Jstr.v "is-hidden")
          (not
             (Model.shows_label r ~zoom:!zoom ~pinching:(Option.is_some !pinch)))
          pill
    | Some {range = None; _} | None ->
        El.set_class (Jstr.v "is-hidden") true pill
  in
  (* A request that never settles (a WebView quirk, a busy camera) must not
     hold the pinch for good: after [stuck_ms] the next target goes anyway.
     With nothing left to send, the zoom is what the track reached, so a
     rejected target is not shown nor pinched from, and a track that no longer
     reports a zoom has none. *)
  let rec send = function
    | None -> ()
    | Some z -> (
        match !camera with
        | None -> sender := Model.Idle
        | Some c ->
            incr request;
            let this = !request in
            let settle () =
              match this = !request with
              | false -> ()
              | true -> (
                  incr request;
                  let s, next = Model.sent !sender in
                  sender := s;
                  match (next, Camera_stream.zoom c.stream, !camera) with
                  | Some _, _, _ -> send next
                  | None, _, _ when Option.is_some !pinch -> ()
                  | None, Some reached, Some {range = Some r; _} ->
                      zoom := Model.snap r reached;
                      show_pill ()
                  | None, None, Some now ->
                      camera := Some {now with range = None};
                      show_pill ()
                  | None, Some _, (Some {range = None; _} | None)
                  | None, None, None ->
                      ())
            in
            let (_ : G.timer_id) = G.set_timeout ~ms:stuck_ms settle in
            Fut.await (Camera_stream.set_zoom c.stream z) (fun r ->
                ignored "zoom" r;
                settle ()))
  in
  let zoom_to z =
    match Float.equal z !zoom with
    | true -> ()
    | false ->
        zoom := z;
        let s, now = Model.send !sender z in
        sender := s;
        send now
  in
  let read_range stream =
    Option.bind (Camera_stream.zoom_capability stream)
      (fun {Camera_stream.min; max; step} -> Model.range ~min ~max ~step)
  in
  let set_camera stream =
    incr generation;
    incr request;
    stop_timer refocus;
    sender := Model.Idle;
    pinch := None;
    press := None;
    pointers := [];
    camera :=
      Option.map
        (fun stream ->
          let range = read_range stream in
          let focus =
            Model.focus
              ~modes:(Camera_stream.focus_modes stream)
              ~points:(Camera_stream.points_of_interest ())
          in
          (zoom :=
             match (range, Camera_stream.zoom stream) with
             | Some r, Some z -> Model.snap r z
             | Some r, None -> r.min
             | None, (Some _ | None) -> 1.);
          {stream; range; focus})
        stream;
    show_pill ()
  in
  let local e =
    let p = Ev.Pointer.as_mouse (Ev.as_type e) in
    ( Ev.Mouse.client_x p -. El.bound_x video,
      Ev.Mouse.client_y p -. El.bound_y video )
  in
  let id e = Ev.Pointer.id (Ev.as_type e) in
  let now () = Performance.now_ms G.performance in
  let distance () =
    match !pointers with
    | [(_, (x1, y1)); (_, (x2, y2))] -> Some (Float.hypot (x2 -. x1) (y2 -. y1))
    | _ -> None
  in
  (* A pinch starts (again) whenever exactly two fingers are down, from the
     zoom at that moment. The capability is read again then: WebView's may
     not be final when the stream starts (once on the emulator a pinch showed
     the pill on a track that reported no zoom). *)
  let begin_pinch () =
    (pinch :=
       match (!camera, distance ()) with
       | Some c, Some d0 -> (
           let range = read_range c.stream in
           camera := Some {c with range};
           match (range, !sender, Camera_stream.zoom c.stream) with
           | None, _, _ -> None
           | Some r, Model.Idle, Some z ->
               zoom := Model.snap r z;
               Some (d0, !zoom)
           | Some _, (Model.Idle | Sending _), _ -> Some (d0, !zoom))
       | Some _, None | None, _ -> None);
    show_pill ()
  in
  let show_ring (x, y) =
    El.set_inline_style (Jstr.v "left") (Jstr.v (Printf.sprintf "%gpx" x)) ring;
    El.set_inline_style (Jstr.v "top") (Jstr.v (Printf.sprintf "%gpx" y)) ring;
    El.set_class (Jstr.v "is-shown") false ring;
    (* Read the layout so the animation restarts on a second tap. *)
    ignore (El.bound_w ring : float);
    El.set_class (Jstr.v "is-shown") true ring;
    stop_timer ring_timer;
    ring_timer :=
      Some
        (G.set_timeout ~ms:ring_ms (fun () ->
             ring_timer := None;
             El.set_class (Jstr.v "is-shown") false ring))
  in
  let focus_at ((x, y) as at) =
    match (!camera, Camera_stream.frame_size video) with
    | Some {focus = Some f; stream; _}, Some {w = vw; h = vh} -> (
        match
          Model.point ~w:(El.bound_w video) ~h:(El.bound_h video)
            ~video_w:(float_of_int vw) ~video_h:(float_of_int vh) ~x ~y
        with
        | None -> ()
        | Some p -> (
            show_ring at;
            stop_timer refocus;
            let single_shot, back =
              match f with
              | Model.Single_shot {then_continuous} -> (true, then_continuous)
              | Points_only -> (false, false)
            in
            let this = !generation in
            Fut.await
              (Camera_stream.focus_at stream ~x:p.x ~y:p.y ~single_shot)
              (ignored "focus");
            refocus :=
              match back with
              | false -> None
              | true ->
                  Some
                    (G.set_timeout ~ms:Model.refocus_ms (fun () ->
                         refocus := None;
                         match this = !generation with
                         | false -> ()
                         | true ->
                             Fut.await
                               (Camera_stream.focus_continuous stream)
                               (ignored "focus")))))
    | Some {focus = Some _ | None; _}, (Some _ | None) | None, _ -> ()
  in
  let down =
    Rb.listen video Ev.pointerdown (fun e ->
        let p = local e in
        pointers := (id e, p) :: List.remove_assoc (id e) !pointers;
        (press :=
           match !pointers with [_] -> Some (id e, p, now ()) | _ -> None);
        begin_pinch ())
  in
  let move =
    Rb.listen video Ev.pointermove (fun e ->
        match List.mem_assoc (id e) !pointers with
        | false -> ()
        | true -> (
            pointers := (id e, local e) :: List.remove_assoc (id e) !pointers;
            match (!camera, !pinch, distance ()) with
            | Some {range = Some r; _}, Some (d0, start), Some d ->
                zoom_to (Model.pinch r ~start ~d0 ~d);
                show_pill ()
            | _ -> ()))
  in
  let lift e =
    pointers := List.remove_assoc (id e) !pointers;
    begin_pinch ()
  in
  let up e =
    let tap =
      match !press with
      | Some (i, (x0, y0), t0) when i = id e ->
          let x, y = local e in
          Model.is_tap ~dx:(x -. x0) ~dy:(y -. y0) ~ms:(now () -. t0)
      | Some _ | None -> false
    in
    press := None;
    lift e;
    match tap with true -> focus_at (local e) | false -> ()
  in
  let cancel e =
    press := None;
    lift e
  in
  let b_up = Rb.listen video Ev.pointerup up in
  let b_cancel = Rb.listen video Ev.pointercancel cancel in
  let release =
    Rb.on_release (fun () ->
        stop_timer refocus;
        stop_timer ring_timer)
  in
  {layer; set_camera; bindings = [down; move; b_up; b_cancel; release]}

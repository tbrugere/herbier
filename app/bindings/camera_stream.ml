type t = Jv.t
type facing = Back | Front

let constraints facing =
  let ideal v = Jv.obj [|("ideal", v)|] in
  Jv.obj
    [|
      ("audio", Jv.false');
      ( "video",
        Jv.obj
          [|
            ( "facingMode",
              ideal
                (Jv.of_string
                   (match facing with Back -> "environment" | Front -> "user"))
            );
            ("width", ideal (Jv.of_int 4096));
            ("height", ideal (Jv.of_int 3072));
            (* Chromium may only expose the zoom capability of a track whose
               request asked for it. *)
            ("zoom", Jv.true');
          |] );
    |]

let has_type ty v = String.equal (Jstr.to_string (Jv.typeof v)) ty

(* A DOMException's [code] is a legacy number, which Cap_call does not read:
   its [name] is what tells a refused permission from a missing camera. *)
let rejected v =
  let name =
    match has_type "object" v && Jv.is_some v with
    | false -> None
    | true -> (
        match Jv.find v "name" with
        | Some n when has_type "string" n -> Some (Jv.to_string n)
        | Some _ | None -> None)
  in
  match (Cap_call.rejected v, name) with
  | Cap_error.Rejected {code = None; message}, Some _ ->
      Cap_error.Rejected {code = name; message}
  | e, _ -> e

let not_supported message =
  Fut.return
    (Error (Cap_error.Rejected {code = Some "NotSupportedError"; message}))

(* The Web APIs called here return a promise or throw a DOMException. *)
let promise o meth args ~ok =
  match Jv.call o meth args with
  | p -> Fut.of_promise' ~ok ~error:rejected p
  | exception Jv.Error e -> Fut.return (Error (rejected (Jv.of_error e)))

let start ?(facing = Back) () =
  let devices = Jv.get (Jv.get Jv.global "navigator") "mediaDevices" in
  match Jv.is_none devices with
  | true -> not_supported "no mediaDevices"
  | false -> promise devices "getUserMedia" [|constraints facing|] ~ok:Fun.id

let attach stream video =
  let v = Brr.El.to_jv video in
  Jv.set v "srcObject" stream;
  Jv.set v "muted" Jv.true';
  Jv.set v "playsInline" Jv.true';
  let played = Jv.call v "play" [||] in
  match Jv.is_some played with
  | true -> ignore (Jv.call played "catch" [|Jv.callback ~arity:1 ignore|])
  | false -> ()

let video_tracks stream =
  Jv.to_list Fun.id (Jv.call stream "getVideoTracks" [||])

let stop stream =
  Jv.to_list Fun.id (Jv.call stream "getTracks" [||])
  |> List.iter (fun track -> ignore (Jv.call track "stop" [||]))

let live stream =
  match video_tracks stream with
  | track :: _ ->
      String.equal (Jv.Jstr.get track "readyState" |> Jstr.to_string) "live"
  | [] -> false

let has_image_capture () = Jv.is_some (Jv.get Jv.global "ImageCapture")

let take_photo stream =
  match (has_image_capture (), video_tracks stream) with
  | false, _ -> not_supported "no ImageCapture"
  | true, [] -> not_supported "no video track"
  | true, track :: _ ->
      let ic = Jv.new' (Jv.get Jv.global "ImageCapture") [|track|] in
      promise ic "takePhoto" [||] ~ok:Brr.Blob.of_jv

let frame video ~quality =
  let v = Brr.El.to_jv video in
  let w = Jv.Int.get v "videoWidth" and h = Jv.Int.get v "videoHeight" in
  match w > 0 && h > 0 with
  | false -> Fut.return (Error (Cap_error.Unexpected "videoWidth"))
  | true ->
      let canvas = Brr_canvas.Canvas.create ~w ~h [] in
      let c = Brr_canvas.C2d.get_context canvas in
      Brr_canvas.C2d.draw_image c
        (Brr_canvas.C2d.image_src_of_el video)
        ~x:0. ~y:0.;
      Canvas_blob.to_blob canvas ~type':"image/jpeg" ~quality

type zoom_capability = {min : float; max : float; step : float}

let number o field =
  match Jv.find o field with
  | Some v when has_type "number" v -> Some (Jv.to_float v)
  | Some _ | None -> None

(* [getCapabilities] and [getSettings] are missing on old WebViews; a track
   without them offers nothing. *)
let track_info stream meth =
  match video_tracks stream with
  | [] -> None
  | track :: _ -> (
      match Jv.find track meth with
      | Some f when has_type "function" f -> (
          match Jv.call track meth [||] with
          | info when has_type "object" info && Jv.is_some info -> Some info
          | _ -> None
          | exception Jv.Error _ -> None)
      | Some _ | None -> None)

let zoom_capability stream =
  let zoom =
    Option.bind (track_info stream "getCapabilities") (fun c ->
        Jv.find c "zoom")
  in
  match Option.map (fun z -> (z, number z "min", number z "max")) zoom with
  | Some (z, Some min, Some max) ->
      Some {min; max; step = Option.value ~default:0. (number z "step")}
  | Some (_, (Some _ | None), _) | None -> None

let zoom stream =
  Option.bind (track_info stream "getSettings") (fun s -> number s "zoom")

let focus_modes stream =
  match
    Option.bind (track_info stream "getCapabilities") (fun c ->
        Jv.find c "focusMode")
  with
  | Some modes when Jv.is_array modes ->
      Jv.to_list Fun.id modes
      |> List.filter_map (fun m ->
          match has_type "string" m with
          | true -> Some (Jv.to_string m)
          | false -> None)
  | Some _ | None -> []

let points_of_interest () =
  let devices = Jv.get (Jv.get Jv.global "navigator") "mediaDevices" in
  match Jv.is_none devices with
  | true -> false
  | false -> (
      match Jv.call devices "getSupportedConstraints" [||] with
      | c when Jv.is_some c -> (
          match Jv.find c "pointsOfInterest" with
          | Some v when has_type "boolean" v -> Jv.to_bool v
          | Some _ | None -> false)
      | _ -> false
      | exception Jv.Error _ -> false)

let apply stream advanced =
  match video_tracks stream with
  | [] -> not_supported "no video track"
  | track :: _ ->
      promise track "applyConstraints"
        [|Jv.obj [|("advanced", Jv.of_list Fun.id [Jv.obj advanced])|]|]
        ~ok:ignore

let set_zoom stream z = apply stream [|("zoom", Jv.of_float z)|]

let focus_at stream ~x ~y ~single_shot =
  let point = Jv.obj [|("x", Jv.of_float x); ("y", Jv.of_float y)|] in
  apply stream
    (Array.append
       [|("pointsOfInterest", Jv.of_list Fun.id [point])|]
       (match single_shot with
       | true -> [|("focusMode", Jv.of_string "single-shot")|]
       | false -> [||]))

let focus_continuous stream =
  apply stream [|("focusMode", Jv.of_string "continuous")|]

type frame_size = {w : int; h : int}

let frame_size video =
  let v = Brr.El.to_jv video in
  match (Jv.Int.get v "videoWidth", Jv.Int.get v "videoHeight") with
  | w, h when w > 0 && h > 0 -> Some {w; h}
  | _ -> None

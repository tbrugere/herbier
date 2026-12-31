type range = {min : float; max : float; step : float}

let range ~min ~max ~step =
  match Float.is_finite min && Float.is_finite max && 0. < min && min < max with
  | false -> None
  | true ->
      let step =
        match Float.is_finite step && step > 0. with
        | true -> step
        | false -> 0.
      in
      Some {min; max; step}

let between lo hi v = Float.max lo (Float.min hi v)

let snap r z =
  match Float.is_nan z with
  | true -> r.min
  | false -> (
      let z = between r.min r.max z in
      match r.step > 0. with
      | false -> z
      | true ->
          between r.min r.max
            (r.min +. (Float.round ((z -. r.min) /. r.step) *. r.step)))

let pinch r ~start ~d0 ~d =
  match d0 > 0. && d >= 0. with
  | false -> snap r start
  | true -> snap r (start *. d /. d0)

let label z =
  String.map (function '.' -> ',' | c -> c) (Printf.sprintf "%.1f" z) ^ "×"

let shows_label r ~zoom ~pinching = pinching || zoom -. r.min > 0.01

type sender = Idle | Sending of {next : float option}

let send s z =
  match s with
  | Idle -> (Sending {next = None}, Some z)
  | Sending _ -> (Sending {next = Some z}, None)

let sent = function
  | Idle | Sending {next = None} -> (Idle, None)
  | Sending {next = Some z} -> (Sending {next = None}, Some z)

let tap_slop_px = 10.
let tap_ms = 500.
let is_tap ~dx ~dy ~ms = Float.hypot dx dy <= tap_slop_px && ms < tap_ms

type point = {x : float; y : float}

let point ~w ~h ~video_w ~video_h ~x ~y =
  match w > 0. && h > 0. && video_w > 0. && video_h > 0. with
  | false -> None
  | true ->
      let scale = Float.max (w /. video_w) (h /. video_h) in
      let shown_w = video_w *. scale and shown_h = video_h *. scale in
      let along v box shown =
        between 0. 1. ((v -. ((box -. shown) /. 2.)) /. shown)
      in
      Some {x = along x w shown_w; y = along y h shown_h}

type focus = Single_shot of {then_continuous : bool} | Points_only

let focus ~modes ~points =
  let has m = List.mem m modes in
  match (points, has "single-shot", has "continuous") with
  | false, _, _ | true, false, false -> None
  | true, true, then_continuous -> Some (Single_shot {then_continuous})
  | true, false, true -> Some Points_only

let refocus_ms = 3000

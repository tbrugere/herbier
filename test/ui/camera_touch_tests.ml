module Camera_touch = Herbier_ui_model.Camera_touch

let camera_touch =
  let eps = 1e-9 in
  let flt = Alcotest.float eps in
  let range_t =
    Alcotest.testable
      (fun f (r : Camera_touch.range) ->
        Format.fprintf f "{%g %g %g}" r.min r.max r.step)
      (fun (a : Camera_touch.range) b ->
        Float.abs (a.min -. b.min) < eps
        && Float.abs (a.max -. b.max) < eps
        && Float.abs (a.step -. b.step) < eps)
  in
  let point_t =
    Alcotest.testable
      (fun f (p : Camera_touch.point) -> Format.fprintf f "{%g %g}" p.x p.y)
      (fun (a : Camera_touch.point) b ->
        Float.abs (a.x -. b.x) < eps && Float.abs (a.y -. b.y) < eps)
  in
  let sender_t =
    Alcotest.testable
      (fun f (s : Camera_touch.sender) ->
        match s with
        | Idle -> Format.fprintf f "Idle"
        | Sending {next = None} -> Format.fprintf f "Sending None"
        | Sending {next = Some z} -> Format.fprintf f "Sending (Some %g)" z)
      ( = )
  in
  let step_t = Alcotest.pair sender_t (Alcotest.option flt) in
  let focus_t =
    Alcotest.testable
      (fun f (x : Camera_touch.focus) ->
        match x with
        | Single_shot {then_continuous} ->
            Format.fprintf f "Single_shot %b" then_continuous
        | Points_only -> Format.fprintf f "Points_only")
      ( = )
  in
  let mk ~min ~max ~step =
    match Camera_touch.range ~min ~max ~step with
    | Some r -> r
    | None -> Alcotest.fail "range expected Some"
  in
  let r_fine = mk ~min:1. ~max:10. ~step:0.1 in
  let r_cont = mk ~min:1. ~max:10. ~step:0. in
  let r_odd = mk ~min:1. ~max:2.25 ~step:0.5 in
  let pt ?(w = 400.) ?(h = 400.) ?(video_w = 800.) ?(video_h = 600.) x y =
    Camera_touch.point ~w ~h ~video_w ~video_h ~x ~y
  in
  [
    Alcotest.test_case "range accepts a usable capability" `Quick (fun () ->
        Alcotest.(check (option range_t))
          "1..10 step 0.1"
          (Some {min = 1.; max = 10.; step = 0.1})
          (Camera_touch.range ~min:1. ~max:10. ~step:0.1));
    Alcotest.test_case
      "range rejects fixed, inverted, non-positive or non-finite" `Quick
      (fun () ->
        let none = Alcotest.(check (option range_t)) in
        none "min = max" None (Camera_touch.range ~min:2. ~max:2. ~step:0.1);
        none "min > max" None (Camera_touch.range ~min:3. ~max:2. ~step:0.1);
        none "min = 0" None (Camera_touch.range ~min:0. ~max:2. ~step:0.1);
        none "min < 0" None (Camera_touch.range ~min:(-1.) ~max:2. ~step:0.1);
        none "nan min" None (Camera_touch.range ~min:nan ~max:2. ~step:0.1);
        none "nan max" None (Camera_touch.range ~min:1. ~max:nan ~step:0.1);
        none "infinite max" None
          (Camera_touch.range ~min:1. ~max:infinity ~step:0.1));
    Alcotest.test_case "range turns a bad step into 0" `Quick (fun () ->
        let step s =
          match Camera_touch.range ~min:1. ~max:5. ~step:s with
          | Some r -> r.step
          | None -> Alcotest.fail "range expected Some"
        in
        Alcotest.check flt "zero" 0. (step 0.);
        Alcotest.check flt "negative" 0. (step (-0.5));
        Alcotest.check flt "nan" 0. (step nan);
        Alcotest.check flt "infinity" 0. (step infinity));
    Alcotest.test_case "snap clamps to the range" `Quick (fun () ->
        Alcotest.check flt "below" 1. (Camera_touch.snap r_fine 0.2);
        Alcotest.check flt "above" 10. (Camera_touch.snap r_fine 50.));
    Alcotest.test_case "snap rounds to the nearest step" `Quick (fun () ->
        Alcotest.check flt "2.34" 2.3 (Camera_touch.snap r_fine 2.34);
        Alcotest.check flt "2.36" 2.4 (Camera_touch.snap r_fine 2.36));
    Alcotest.test_case "snap with step 0 does not round" `Quick (fun () ->
        Alcotest.check flt "2.345" 2.345 (Camera_touch.snap r_cont 2.345));
    Alcotest.test_case "snap reaches max when not a multiple of step" `Quick
      (fun () ->
        Alcotest.check flt "max" 2.25 (Camera_touch.snap r_odd 2.25);
        Alcotest.check flt "above max" 2.25 (Camera_touch.snap r_odd 3.);
        Alcotest.check flt "2.2" 2. (Camera_touch.snap r_odd 2.2));
    Alcotest.test_case "snap of nan is min" `Quick (fun () ->
        Alcotest.check flt "nan" 1. (Camera_touch.snap r_fine nan));
    Alcotest.test_case "pinch scales the start zoom by the distance ratio"
      `Quick (fun () ->
        Alcotest.check flt "doubling" 2.
          (Camera_touch.pinch r_cont ~start:1. ~d0:100. ~d:200.);
        Alcotest.check flt "halving" 1.5
          (Camera_touch.pinch r_cont ~start:3. ~d0:100. ~d:50.));
    Alcotest.test_case "pinch is clamped to the range" `Quick (fun () ->
        Alcotest.check flt "max" 10.
          (Camera_touch.pinch r_cont ~start:5. ~d0:100. ~d:300.);
        Alcotest.check flt "min" 1.
          (Camera_touch.pinch r_cont ~start:2. ~d0:100. ~d:10.));
    Alcotest.test_case "pinch is rounded to the step" `Quick (fun () ->
        Alcotest.check flt "2.34" 2.3
          (Camera_touch.pinch r_fine ~start:1. ~d0:100. ~d:234.));
    Alcotest.test_case "pinch with a degenerate distance keeps the start" `Quick
      (fun () ->
        Alcotest.check flt "d0 = 0" 2.3
          (Camera_touch.pinch r_fine ~start:2.34 ~d0:0. ~d:200.);
        Alcotest.check flt "d0 < 0" 2.3
          (Camera_touch.pinch r_fine ~start:2.34 ~d0:(-5.) ~d:200.);
        Alcotest.check flt "d < 0" 2.3
          (Camera_touch.pinch r_fine ~start:2.34 ~d0:100. ~d:(-1.)));
    Alcotest.test_case "label shows one decimal, a comma and a cross" `Quick
      (fun () ->
        let s = Alcotest.string in
        Alcotest.check s "2.34" "2,3×" (Camera_touch.label 2.34);
        Alcotest.check s "1." "1,0×" (Camera_touch.label 1.);
        Alcotest.check s "10." "10,0×" (Camera_touch.label 10.);
        Alcotest.check s "4.96" "5,0×" (Camera_touch.label 4.96));
    Alcotest.test_case "the label shows while pinching or above min" `Quick
      (fun () ->
        let b = Alcotest.bool in
        Alcotest.check b "pinching at min" true
          (Camera_touch.shows_label r_fine ~zoom:1. ~pinching:true);
        Alcotest.check b "idle at min" false
          (Camera_touch.shows_label r_fine ~zoom:1. ~pinching:false);
        Alcotest.check b "min + 0.005" false
          (Camera_touch.shows_label r_fine ~zoom:1.005 ~pinching:false);
        Alcotest.check b "min + 0.5" true
          (Camera_touch.shows_label r_fine ~zoom:1.5 ~pinching:false));
    Alcotest.test_case "send starts at once when idle" `Quick (fun () ->
        Alcotest.check step_t "idle"
          (Sending {next = None}, Some 2.)
          (Camera_touch.send Idle 2.));
    Alcotest.test_case "send while sending keeps only the latest target" `Quick
      (fun () ->
        let s1, o1 = Camera_touch.send (Sending {next = None}) 3. in
        Alcotest.check step_t "first waits"
          (Sending {next = Some 3.}, None)
          (s1, o1);
        Alcotest.check step_t "second replaces"
          (Sending {next = Some 4.}, None)
          (Camera_touch.send s1 4.));
    Alcotest.test_case "sent sends the waiting target, then goes idle" `Quick
      (fun () ->
        let s1, _ = Camera_touch.send (Sending {next = Some 3.}) 4. in
        let s2, o2 = Camera_touch.sent s1 in
        Alcotest.check step_t "waiting sent"
          (Sending {next = None}, Some 4.)
          (s2, o2);
        Alcotest.check step_t "then idle" (Idle, None) (Camera_touch.sent s2);
        Alcotest.check step_t "idle stays idle" (Idle, None)
          (Camera_touch.sent Idle));
    Alcotest.test_case "constants" `Quick (fun () ->
        Alcotest.check flt "tap_slop_px" 10. Camera_touch.tap_slop_px;
        Alcotest.check flt "tap_ms" 500. Camera_touch.tap_ms;
        Alcotest.(check int) "refocus_ms" 3000 Camera_touch.refocus_ms);
    Alcotest.test_case "is_tap within slop and time" `Quick (fun () ->
        let b = Alcotest.bool in
        Alcotest.check b "still, quick" true
          (Camera_touch.is_tap ~dx:0. ~dy:0. ~ms:100.);
        Alcotest.check b "exactly 10 px" true
          (Camera_touch.is_tap ~dx:6. ~dy:8. ~ms:100.);
        Alcotest.check b "beyond 10 px" false
          (Camera_touch.is_tap ~dx:8. ~dy:8. ~ms:100.);
        Alcotest.check b "exactly 500 ms" false
          (Camera_touch.is_tap ~dx:0. ~dy:0. ~ms:500.);
        Alcotest.check b "499 ms" true
          (Camera_touch.is_tap ~dx:0. ~dy:0. ~ms:499.));
    Alcotest.test_case "point maps a tap through object-fit cover" `Quick
      (fun () ->
        let p = Alcotest.option point_t in
        Alcotest.check p "square box, centre"
          (Some {x = 0.5; y = 0.5})
          (pt 200. 200.);
        Alcotest.check p "square box, top-left"
          (Some {x = 0.125; y = 0.})
          (pt 0. 0.);
        Alcotest.check p "portrait box, centre"
          (Some {x = 0.5; y = 0.5})
          (pt ~w:400. ~h:800. ~video_w:1920. ~video_h:1080. 200. 400.);
        Alcotest.check p "portrait box, top-left"
          (Some {x = 0.359375; y = 0.})
          (pt ~w:400. ~h:800. ~video_w:1920. ~video_h:1080. 0. 0.));
    Alcotest.test_case "point with the frame's own aspect is the identity"
      `Quick (fun () ->
        let p = Alcotest.option point_t in
        Alcotest.check p "far corner"
          (Some {x = 1.; y = 1.})
          (pt ~w:400. ~h:300. 400. 300.);
        Alcotest.check p "near corner"
          (Some {x = 0.; y = 0.})
          (pt ~w:400. ~h:300. 0. 0.));
    Alcotest.test_case "point clamps a tap outside the box" `Quick (fun () ->
        Alcotest.check (Alcotest.option point_t) "outside"
          (Some {x = 0.; y = 0.})
          (pt (-500.) (-10.));
        Alcotest.check (Alcotest.option point_t) "beyond"
          (Some {x = 1.; y = 1.})
          (pt 5000. 5000.));
    Alcotest.test_case "point is None for a non-positive size" `Quick (fun () ->
        let p = Alcotest.option point_t in
        Alcotest.check p "w = 0" None (pt ~w:0. 10. 10.);
        Alcotest.check p "h = 0" None (pt ~h:0. 10. 10.);
        Alcotest.check p "video_w = 0" None (pt ~video_w:0. 10. 10.);
        Alcotest.check p "video_h = 0" None (pt ~video_h:0. 10. 10.));
    Alcotest.test_case "focus picks single-shot when offered" `Quick (fun () ->
        let f = Alcotest.option focus_t in
        Alcotest.check f "both modes"
          (Some (Single_shot {then_continuous = true}))
          (Camera_touch.focus
             ~modes:["continuous"; "single-shot"; "manual"]
             ~points:true);
        Alcotest.check f "single-shot only"
          (Some (Single_shot {then_continuous = false}))
          (Camera_touch.focus ~modes:["single-shot"] ~points:true));
    Alcotest.test_case "focus with continuous only is points only" `Quick
      (fun () ->
        Alcotest.check (Alcotest.option focus_t) "continuous" (Some Points_only)
          (Camera_touch.focus ~modes:["continuous"] ~points:true));
    Alcotest.test_case "focus does nothing without a usable mode or points"
      `Quick (fun () ->
        let f = Alcotest.option focus_t in
        Alcotest.check f "manual only" None
          (Camera_touch.focus ~modes:["manual"] ~points:true);
        Alcotest.check f "none only" None
          (Camera_touch.focus ~modes:["none"] ~points:true);
        Alcotest.check f "no modes" None
          (Camera_touch.focus ~modes:[] ~points:true);
        Alcotest.check f "no points support" None
          (Camera_touch.focus
             ~modes:["continuous"; "single-shot"]
             ~points:false));
  ]

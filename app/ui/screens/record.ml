module Fr_text = Herbier_ui_model.Fr_text
module Gps = Herbier_ui_model.Gps
module Record_plan = Herbier_ui_model.Record_plan
module Shot_row = Herbier_ui_model.Shot_row
module Incoming_photos = Herbier_ui_model.Incoming_photos
module List_patch = Herbier_ui_model.List_patch
open Brr
module Db = Herbier_store_io.Db
module Plants = Herbier_store.Plants
module Observations = Herbier_store.Observations
module Search = Herbier_store.Search
module Plant = Herbier_domain.Plant
module Plant_id = Herbier_domain.Ids.Plant_id
module Observation = Herbier_domain.Observation
module Observation_id = Herbier_domain.Ids.Observation_id
module Capture = Herbier_photos_io.Capture
module Object_url = Herbier_bindings.Object_url
module Camera_stream = Herbier_bindings.Camera_stream
module Cap_volume_key = Herbier_bindings.Cap_volume_key
module Cap_error = Herbier_bindings.Cap_error
module RList = ReactiveData.RList
module W = Widgets

let cls = Html.cls
let log = Log.error ~scope:"noter"

type suggestion = {plant : Plant.t; seen_here : bool}

let button = Html.button

type discard = Discard | Continue

(* A photo of the row and its preview's object URL. *)
type shot = Capture.shot * Jstr.t

(* The observation written by the first Enregistrer, and whether 4h is asked
   to open the identification layer: a retry lands where that save would
   have. *)
type saved = {observation : Observation.t; identify : bool}

(* A Ready shot is identified by its object URL. *)
let same_slot : shot Shot_row.slot -> shot Shot_row.slot -> bool =
  Shot_row.equal_slot (fun (_, a) (_, b) -> Jstr.equal a b)

let photos_not_saved n =
  Printf.sprintf "%s. Réessayez."
    (Fr_text.plural n "photo non enregistrée" "photos non enregistrées")

let v app =
  let db = App.db app and state = App.state app in
  (* style: section banners because the sections of this one screen share its
     state (camera, row, name, save) and splitting [v] would thread it all: the
     shutter writes the row, the save reads the row, the name and the GPS. *)
  (* Camera *)
  let video =
    El.video
      ~at:[cls "record__video"; At.v (Jstr.v "playsinline") Jstr.empty]
      []
  in
  let touch = W.Viewfinder_touch.v ~video in
  let camera_note = El.p ~at:[cls "record__camera-note"; cls "is-hidden"] [] in
  (* style: the open viewfinder, the facing, the open's number, the released
     flag and the stored observation are refs because they are read and written
     from DOM and future callbacks only and never shown. *)
  let viewfinder = ref None
  and facing = ref Camera_stream.Back
  and camera_seq = ref 0
  and released = ref false
  and stored = ref None in
  (* Every start and stop takes a new number: an open that resolves after a
     later start or stop (a second flip, the screen left) closes its own
     stream. *)
  let stop_camera () =
    incr camera_seq;
    Option.iter Capture.close_viewfinder !viewfinder;
    viewfinder := None;
    touch.set_camera None
  in
  let start_camera () =
    incr camera_seq;
    let this_open = !camera_seq in
    Fut.await (Capture.open_viewfinder ~facing:!facing ~video ()) (function
      | Ok v when this_open <> !camera_seq -> Capture.close_viewfinder v
      | Ok v ->
          viewfinder := Some v;
          touch.set_camera (Some (Capture.camera v));
          El.set_class (Jstr.v "is-hidden") true camera_note
      | Error _ when this_open <> !camera_seq -> ()
      | Error e ->
          El.set_children camera_note
            [
              El.txt'
                "Caméra indisponible. Les photos peuvent venir de la galerie.";
            ];
          El.set_class (Jstr.v "is-hidden") false camera_note;
          log "camera" (Capture.error_to_string e))
  in
  start_camera ();
  let gps = Gps_fix.start ~on_error:(log "gps") () in
  (* Shots *)
  let thumbs, thumbs_handle = RList.create [] in
  let row, set_row =
    React.S.create ~eq:( == ) (Shot_row.empty : shot Shot_row.t)
  in
  let items () = Shot_row.ready (React.S.value row) in
  (* Every change of the row goes through here: the thumbnails get the edits
     only, so the others keep their <img> nodes. *)
  let update f =
    let old = React.S.value row in
    let next = f old in
    Rb.patch thumbs_handle
      (List_patch.diff ~same:same_slot ~equal:same_slot (Shot_row.slots old)
         (Shot_row.slots next));
    set_row next
  in
  let saving, set_saving = React.S.create false in
  let save_error, set_save_error = React.S.create None in
  let with_url (s : Capture.shot) = (s, Object_url.create s.preview.jpeg) in
  let append shots =
    match !released with
    | true -> ()
    | false -> update (Shot_row.append (List.map with_url shots))
  in
  let remove url =
    update (Shot_row.remove (fun (_, u) -> Jstr.equal u url));
    Object_url.revoke url
  in
  let settle_incoming ~written (o : Observation.t) =
    State.change_incoming state (Incoming_photos.settle ~written o.id)
  in
  let attach_failed () =
    ignore
      (W.Toast.show ~ms:Herbier_ui_model.Observation_plan.toast_ms
         Record_plan.attach_failed
        : Rb.binding)
  in
  (* A capture Enregistrer handed to its observation (M8.88): written to it
     when it settles, even after 4d is gone; a failure leaves the observation
     with its other photos, or none, and says so. No object URL is made. *)
  let attach r =
    match !stored with
    | None -> ()
    | Some {observation = o; identify = _} -> (
        match r with
        | Error e ->
            log "shutter" (Capture.error_to_string e);
            settle_incoming ~written:false o;
            attach_failed ()
        | Ok s ->
            Fut.await (App.save_photos app ~observation:o [s]) (fun failed ->
                match failed with
                | [] -> settle_incoming ~written:true o
                | _ :: _ ->
                    settle_incoming ~written:false o;
                    attach_failed ()))
  in
  (* Closing the camera fails the captures in flight: after the release it
     waits for the handed ones. *)
  let close_when_attached () =
    match (!released, Shot_row.attaching (React.S.value row)) with
    | true, 0 -> stop_camera ()
    | true, _ | false, _ -> ()
  in
  (* The placeholder is in the row before the capture starts; a capture that
     settles after the screen is gone, or for a slot no longer pending, makes
     no object URL. *)
  let shoot v =
    let next, ticket = Shot_row.begin_capture (React.S.value row) in
    update (Fun.const next);
    Fut.await (Capture.shutter v) (fun r ->
        match (Shot_row.fate ticket (React.S.value row), !released) with
        | Attach, (true | false) ->
            update (Shot_row.drop ticket);
            attach r;
            close_when_attached ()
        | Fill, false -> (
            match r with
            | Ok s -> update (Shot_row.fill ticket (with_url s))
            | Error e ->
                update (Shot_row.drop ticket);
                log "shutter" (Capture.error_to_string e))
        | Fill, true | Discard, (true | false) -> (
            match r with
            | Ok _ -> ()
            | Error e -> log "shutter" (Capture.error_to_string e)))
  in
  let thumb_x label =
    button ~label ["record__thumb-x"]
      [El.span ~at:[cls "record__thumb-disc"] [W.Icon.el ~size:16 W.Icon.Close]]
  in
  (* A placeholder's ✕ gives up on its capture (one that never settles); a
     handed one is no longer awaited by 4h. *)
  let thumb : shot Shot_row.slot -> El.t * Rb.binding list = function
    | Pending ticket ->
        let x = thumb_x Record_plan.cancel_pending_label in
        let el =
          El.div
            ~at:[cls "record__thumb"; cls "record__thumb--pending"]
            [
              El.span
                ~at:
                  [
                    At.v (Jstr.v "role") (Jstr.v "img");
                    At.v (Jstr.v "aria-label")
                      (Jstr.v Record_plan.pending_label);
                  ]
                [];
              x;
            ]
        in
        let click, b = Rb.click x in
        let give_up () =
          let handed =
            Shot_row.(equal_fate Attach (fate ticket (React.S.value row)))
          in
          update (Shot_row.drop ticket);
          match (handed, !stored) with
          | true, Some {observation = o; identify = _} ->
              settle_incoming ~written:false o
          | true, None | false, (Some _ | None) -> ()
        in
        (el, [b; Rb.act click give_up])
    | Ready (_, url) ->
        let x = thumb_x "Retirer la photo" in
        let el =
          El.div
            ~at:[cls "record__thumb"]
            [El.img ~at:[At.src url; At.v (Jstr.v "alt") Jstr.empty] (); x]
        in
        let click, b = Rb.click x in
        (el, [b; Rb.act click (fun () -> remove url)])
  in
  let gallery = button ["record__gallery"] [El.txt' "galerie"] in
  let shutter =
    button ~label:Record_plan.shutter_label ["record__shutter"]
      [W.Icon.el ~size:32 W.Icon.Photo_camera]
  in
  let flip =
    button ~label:Record_plan.flip_label ["record__flip"]
      [W.Icon.el W.Icon.Cameraswitch]
  in
  let close =
    button ~label:"Fermer" ["record__close"] [W.Icon.el W.Icon.Close]
  in
  (* Name and suggestions *)
  let name = W.Text_field.v ~placeholder:"Nom de la plante — facultatif" () in
  El.set_class (Jstr.v "record__name") true name.el;
  (* style: refs because [plants] and [observations] feed [suggest] and
     [chosen] feeds [save]; written by the one-time load, a chip tap and each
     query, and never shown. *)
  let plants = ref []
  and observations = ref []
  and chosen = ref None
  and query_seq = ref 0 in
  let suggestions, suggestions_handle = RList.create [] in
  let suggest () =
    incr query_seq;
    let this_query = !query_seq in
    let text = React.S.value name.value in
    let here =
      match React.S.value gps with
      | Gps.Fix p -> Record_plan.seen_here ~here:p !observations !plants
      | Gps.Searching | Gps.No_fix -> []
    in
    let matching =
      match Search.plants text with None -> Fut.ok [] | Some q -> Db.all db q
    in
    Fut.await matching (function
      | Error e -> log "search" (Db.error_to_string e)
      | Ok _ when this_query <> !query_seq -> ()
      | Ok found ->
          let top_matches = List.take 3 found in
          let fresh (p : Plant.t) =
            not
              (List.exists
                 (fun (q : Plant.t) -> Plant_id.equal p.id q.id)
                 top_matches)
          in
          let here = List.take 4 (List.filter fresh here) in
          RList.set suggestions_handle
            (List.map (fun plant -> {plant; seen_here = false}) top_matches
            @ List.map (fun plant -> {plant; seen_here = true}) here))
  in
  Fut.await
    (let open Fut.Result_syntax in
     let* ps = Db.all db Plants.list in
     let+ os = Db.all db Observations.list in
     (ps, os))
    (function
      | Error e -> log "load" (Db.error_to_string e)
      | Ok (ps, os) ->
          plants := ps;
          observations := os;
          suggest ());
  let suggestion s =
    let label =
      match s.seen_here with
      | false -> s.plant.display_name ^ " · déjà en collection"
      | true -> s.plant.display_name
    in
    let el = button ["record__suggestion"] [El.txt' label] in
    El.set_class (Jstr.v "record__suggestion--here") s.seen_here el;
    let click, b = Rb.click el in
    ( el,
      [
        b;
        Rb.act click (fun () ->
            chosen := Some s.plant;
            name.set s.plant.display_name);
      ] )
  in
  let here_label =
    El.span
      ~at:[cls "record__here-label"; cls "is-hidden"]
      [El.txt' "Vues ici ↓"]
  in
  let suggestion_list = El.div ~at:[cls "record__suggestions"] [] in
  (* Save *)
  let save_button =
    button ~label:Record_plan.save_label ["record__save"]
      [W.Icon.el ~size:28 W.Icon.Check]
  in
  let save_note = El.p ~at:[cls "record__save-note"; cls "is-hidden"] [] in
  let fail message =
    set_saving false;
    set_save_error (Some message)
  in
  (* Captures still pending once the observation is stored become its own
     ([attach] in [shoot]); 4h shows them loading. *)
  let hand_over (o : Observation.t) =
    let next, tickets = Shot_row.hand_over (React.S.value row) in
    update (Fun.const next);
    List.iter
      (fun _ -> State.change_incoming state (Incoming_photos.add o.id))
      tickets
  in
  (* Shots added while saving (a gallery pick resolving late) are saved on the
     next round. *)
  let rec save_shots ({observation = o; identify} as round) =
    hand_over o;
    let shots = List.map fst (items ()) in
    Fut.await (App.save_photos app ~observation:o shots) (fun failed ->
        let saved (s, _) = List.memq s shots && not (List.memq s failed) in
        let gone = List.filter saved (items ()) in
        update (Shot_row.remove saved);
        List.iter (fun (_, u) -> Object_url.revoke u) gone;
        match (failed, items ()) with
        | [], [] -> (
            match !released with
            | true -> ()
            | false ->
                Route.replace
                  (Route.Modal (Route.Recorded {observation = o.id; identify})))
        | [], _ :: _ -> save_shots round
        | _ :: _, _ -> fail (photos_not_saved (List.length failed)))
  in
  let observation () =
    let open Fut.Result_syntax in
    let now = Ptime_clock.now () in
    let fix = Gps.position (React.S.value gps) in
    let at, position =
      Record_plan.when_where ~now ~fix
        (List.map
           (function
             (* a shutter's: no EXIF, it is now and here *)
             | Shot_row.Pending _ -> (None, None)
             | Ready ((s : Capture.shot), _) ->
                 (s.exif.taken_at, s.exif.position))
           (Shot_row.slots (React.S.value row)))
    in
    (* Read now, not at opening: the one-time load may not be in yet. *)
    let* plants = Db.all db Plants.list in
    let observation plant_id =
      {
        Observation.id = Observation_id.fresh ();
        plant_id;
        at;
        position;
        place_label = None;
        place_derived = None;
        place_detail = None;
        note = None;
        created_at = now;
        updated_at = now;
        deleted_at = None;
      }
    in
    let saved edits =
      Fut.map (Result.map (fun (_ : int) -> ())) (App.save app edits)
    in
    let target =
      Record_plan.target ~plants ~chosen:!chosen (React.S.value name.value)
    in
    let o, write =
      match target with
      | Existing p ->
          let o = observation (Some p.id) in
          (o, saved [Observations.upsert o])
      | Free n ->
          let p = Plant.v ~id:(Plant_id.fresh ()) ~at:now n in
          let o = observation (Some p.id) in
          (o, saved [Plants.upsert p; Observations.upsert o])
      | To_identify ->
          let o = observation None in
          (o, saved [Observations.upsert o])
    in
    let identify =
      Record_plan.identify_after_save
        ~on_photo:(React.S.value (App.identify_on_photo app))
        (React.S.value (App.identify_gate app))
        target
    in
    let+ () = write in
    {observation = o; identify}
  in
  (* The [disabled] attribute is the gate a tap meets; this one covers a
     programmatic click. *)
  let save () =
    match (React.S.value saving, Shot_row.can_save (React.S.value row)) with
    | true, (true | false) | false, false -> ()
    | false, true -> (
        set_saving true;
        set_save_error None;
        match !stored with
        | Some saved -> save_shots saved
        | None ->
            Fut.await (observation ()) (function
              | Error e ->
                  log "save" (Db.error_to_string e);
                  fail "Enregistrement impossible. Réessayez."
              | Ok saved ->
                  stored := Some saved;
                  save_shots saved))
  in
  let idle f () =
    match React.S.value saving with true -> () | false -> f ()
  in
  (* The shutter button and the volume-down key. *)
  let take_photo =
    idle (fun () -> match !viewfinder with None -> () | Some v -> shoot v)
  in
  (* Volume down is the shutter while 4d is up: a listener resolving after
     the release is removed at once and never enables the key. *)
  let volume_listener = ref None in
  Fut.await (Cap_volume_key.on_volume_down take_photo) (function
    | Error (Cap_error.Unavailable _) -> ()
    | Error e -> log "volume" (Cap_error.to_string e)
    | Ok l when !released -> ignore (Cap_volume_key.remove l : _ Fut.t)
    | Ok l ->
        volume_listener := Some l;
        Fut.await (Cap_volume_key.enable ()) (function
          | Ok () -> ()
          | Error e -> log "volume" (Cap_error.to_string e)));
  let release_volume () =
    Option.iter
      (fun l ->
        ignore (Cap_volume_key.disable () : _ Fut.t);
        ignore (Cap_volume_key.remove l : _ Fut.t))
      !volume_listener;
    volume_listener := None
  in
  let discard =
    W.Dialog.v ~title:"Abandonner ces photos ?"
      ~text:"Elles ne sont pas encore enregistrées."
      [
        (W.Button.Danger, "Abandonner", Discard);
        (W.Button.Secondary, "Continuer", Continue);
      ]
  in
  let offline =
    El.span ~at:[cls "record__pill"; cls "record__pill--offline"] []
  in
  let gps_text = El.span [] in
  let gps_pill =
    El.span
      ~at:[cls "record__pill"]
      [El.span ~at:[cls "record__dot"] []; gps_text]
  in
  let thumb_list = El.div ~at:[cls "record__thumb-list"] [] in
  let suggestion_row =
    El.div ~at:[cls "record__suggestion-row"] [suggestion_list; here_label]
  in
  let el =
    El.div
      ~at:[cls "record"]
      [
        video;
        touch.layer;
        camera_note;
        El.div ~at:[cls "record__top"] [close; offline; gps_pill];
        El.div
          ~at:[cls "record__bottom"]
          [
            El.div ~at:[cls "record__thumbs"] [thumb_list; gallery];
            El.div ~at:[cls "record__naming"] [name.el; suggestion_row];
            save_note;
            El.div ~at:[cls "record__controls"] [flip; shutter; save_button];
          ];
        discard.el;
      ]
  in
  let close_click, b_close = Rb.click close in
  let gallery_click, b_gallery = Rb.click gallery in
  let flip_click, b_flip = Rb.click flip in
  let shutter_click, b_shutter = Rb.click shutter in
  let save_click, b_save = Rb.click save_button in
  let bindings =
    List.concat
      [
        [
          b_close;
          b_gallery;
          b_flip;
          b_shutter;
          b_save;
          Rb.on_release (fun () ->
              released := true;
              release_volume ();
              close_when_attached ();
              List.iter (fun (_, u) -> Object_url.revoke u) (items ()));
          Rb.rlist thumb_list thumb thumbs;
          Rb.rlist suggestion_list suggestion suggestions;
          Rb.attr save_button "disabled"
            (React.S.map
               (fun r ->
                 match Shot_row.can_save r with
                 | true -> None
                 | false -> Some "")
               row);
          Rb.attr save_button "aria-busy"
            (React.S.map
               (function true -> Some "true" | false -> None)
               saving);
          Rb.text save_note (React.S.map (Option.value ~default:"") save_error);
          Rb.class_ save_note "is-hidden"
            (React.S.map Option.is_none save_error);
        ];
        List.map
          (fun el ->
            Rb.attr el "disabled"
              (React.S.map (function true -> Some "" | false -> None) saving))
          [close; shutter; gallery; flip];
        [
          Rb.act close_click
            (idle (fun () ->
                 match Shot_row.slots (React.S.value row) with
                 | [] -> Route.back ()
                 | _ :: _ -> discard.show ()));
          Rb.act discard.choice (function
            | Discard -> idle Route.back ()
            | Continue -> ());
          Rb.act shutter_click take_photo;
          Rb.act gallery_click
            (idle (fun () ->
                 Fut.await (Capture.pick ~limit:10) (function
                   | Ok shots -> append shots
                   | Error e -> log "gallery" (Capture.error_to_string e))));
          Rb.act flip_click
            (idle (fun () ->
                 stop_camera ();
                 (facing :=
                    match !facing with
                    | Camera_stream.Back -> Camera_stream.Front
                    | Front -> Back);
                 start_camera ()));
          Rb.act save_click save;
          Rb.act (React.S.changes name.value) (fun text ->
              (match !chosen with
              | Some (p : Plant.t) when not (String.equal p.display_name text)
                ->
                  chosen := None
              | Some _ | None -> ());
              suggest ());
          Rb.act (React.S.changes gps) (fun _ -> suggest ());
          Rb.class_ here_label "is-hidden"
            (React.S.map
               (fun l -> not (List.exists (fun s -> s.seen_here) l))
               (RList.signal suggestions));
          Rb.text gps_text
            (React.S.map
               (function
                 | Gps.Searching -> "Position…"
                 | Gps.Fix _ -> "Position acquise"
                 | Gps.No_fix -> "Sans position")
               gps);
          Rb.class_ gps_pill "record__pill--fix"
            (React.S.map
               (function
                 | Gps.Fix _ -> true | Gps.(Searching | No_fix) -> false)
               gps);
          Rb.text offline
            (React.S.l2
               (fun ({online} : State.network) q ->
                 Herbier_ui_model.Network_text.banner ~online
                   ~pending:(Herbier_ui_model.Drive_text.pending_count q)
                 |> Option.value ~default:"")
               (State.network state) (App.upload_queue app));
          Rb.class_ offline "is-hidden"
            (React.S.map
               (fun (n : State.network) -> n.online)
               (State.network state));
        ];
        name.bindings;
        discard.bindings;
        touch.bindings;
      ]
  in
  {Screen.el; bindings; ready = Screen.now}

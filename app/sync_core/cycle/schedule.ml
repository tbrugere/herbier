type trigger =
  | Start
  | Resume
  | Local_write
  | Signed_in
  | Manual
  | Retry_timer
  | Backgrounded
[@@deriving eq, show]

type action = Run of trigger | Wait of Ptime.Span.t | Cancel_timer | Nothing
[@@deriving eq, show]

type state =
  | Idle of {attempt : int}
  | Running of {attempt : int; again : trigger option; background : bool}
  | Waiting of {attempt : int}
[@@deriving eq, show]

let trigger_to_string = function
  | Start -> "start"
  | Resume -> "resume"
  | Local_write -> "local write"
  | Signed_in -> "signed in"
  | Manual -> "manual"
  | Retry_timer -> "retry"
  | Backgrounded -> "backgrounded"

let state_to_string = function
  | Idle {attempt} -> Printf.sprintf "idle (attempt %d)" attempt
  | Running {attempt; again; background} ->
      Printf.sprintf "running (attempt %d%s%s)" attempt
        (match again with Some _ -> ", again" | None -> "")
        (match background with true -> ", background" | false -> "")
  | Waiting {attempt} -> Printf.sprintf "waiting (attempt %d)" attempt

let initial = Idle {attempt = 0}

let trigger state trigger =
  match (state, trigger) with
  | Idle _, (Retry_timer | Backgrounded) -> (state, Nothing)
  | Idle {attempt}, (Start | Resume | Local_write | Signed_in | Manual) ->
      (Running {attempt; again = None; background = false}, Run trigger)
  | Running {attempt; again; background = _}, Backgrounded ->
      (Running {attempt; again; background = true}, Nothing)
  | Running _, Retry_timer -> (state, Nothing)
  (* A write must not replace a pending trigger that cuts the backoff (see
     [Waiting] below), or a failed cycle would wait instead of running it. *)
  | ( Running
        {
          attempt;
          again =
            Some
              (Start | Resume | Signed_in | Manual | Retry_timer | Backgrounded)
            as again;
          background = _;
        },
      Local_write ) ->
      (Running {attempt; again; background = false}, Nothing)
  | ( Running {attempt; again = _; background = _},
      (Start | Resume | Local_write | Signed_in | Manual) ) ->
      (Running {attempt; again = Some trigger; background = false}, Nothing)
  | Waiting {attempt}, Backgrounded -> (Idle {attempt}, Cancel_timer)
  (* A local write can come many times a second (the upload queue commits as
     it goes): after a failed cycle it waits for the retry timer, whose cycle
     pushes it anyway. The other triggers are rare and may change the outcome
     (a sign-in, a resume, the user's « Synchroniser »): they run at once. *)
  | Waiting _, Local_write -> (state, Nothing)
  | Waiting {attempt}, (Start | Resume | Signed_in | Manual | Retry_timer) ->
      (Running {attempt; again = None; background = false}, Run trigger)

let finished state stop =
  match (state, stop) with
  | (Idle _ | Waiting _), _ -> (state, Nothing)
  | Running {again = Some rerun; attempt = _; background}, None ->
      (Running {attempt = 0; again = None; background}, Run rerun)
  | Running {again = None; attempt = _; background = _}, None ->
      (Idle {attempt = 0}, Nothing)
  | Running {attempt; again; background}, Some stop -> (
      match (Outcome.retries stop, background, again) with
      | false, _, _ -> (Idle {attempt = 0}, Nothing)
      | true, true, _ -> (Idle {attempt = attempt + 1}, Nothing)
      (* As [Waiting] + a trigger, above. *)
      | ( true,
          false,
          Some
            ((Start | Resume | Signed_in | Manual | Retry_timer | Backgrounded)
             as rerun) ) ->
          (Running {attempt = attempt + 1; again = None; background}, Run rerun)
      | true, false, (Some Local_write | None) ->
          let attempt = attempt + 1 in
          (Waiting {attempt}, Wait (Backoff.delay ~attempt)))

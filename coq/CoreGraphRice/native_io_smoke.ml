open Native_io
let rec exact alphabet n =
  if n = 0 then [[]]
  else List.concat_map (fun hd -> List.map (List.cons hd) (exact alphabet (n-1))) alphabet
let words alphabet n = List.concat (List.init (n+1) (exact alphabet))
let expect message guard = if not guard then failwith message
let raw_run p x fuel = Option.map tape_output (native_run p (native_initial p x) fuel)
let () =
  let empty = {graph_start = 0; graph_rules = []} in
  let program i j dir =
    {graph_start = i; graph_rules =
      [{rule_state=i; rule_symbol=0; rule_next_state=j; rule_write_symbol=2; rule_direction=dir}]} in
  let qs = [empty; program 0 1 GoRight; program 3 0 GoLeft] in
  let counts = ref 0 in
  List.iter (fun p ->
    List.iter (fun args ->
      let code = encode_binary_input p args in
      List.iter (fun tail ->
        let framed = delimited_binary_query p args tail in
        expect "strict query boundary" (strict_read_binary_query (code@tail) = Some ((p,args),tail));
        expect "native retag and recover" (
          Option.bind (raw_run native_delimited_retagger framed (List.length code + 2))
            decode_tagged_query = Some (p,args));
        expect "plain, unterminated input not accepted"
          (raw_run native_delimited_retagger code (List.length code + 9) = None);
        incr counts
      ) [[];[0];[2;7;0]]
    ) (words [0;1;2;3] 3)
  ) qs;
  let parses = ref 0 in
  List.iter (fun p ->
    List.iter (fun args ->
      let code = encode_binary_input p args in
      List.iter (fun tail ->
        let tape = code @ tail in
        let cells = List.length tape + 2 in
        let fuel = 8 * cells * cells in
        let padded_tail = match tail with [] -> [0] | _ -> tail in
        expect "native length parser, original wire format"
          (Option.bind (raw_run native_length_parser tape fuel) observe_native_query
           = Some ((p,args),padded_tail));
        incr parses
      ) [[];[0];[1;1;0];[0;1;0;1]]
    ) (words [0;1;2;3] 3)
  ) qs;
  expect "implicit blank is not physical EOF"
    (Option.bind (raw_run native_length_parser [1;1;0;0;0] 100) observe_native_query
      = Some ((empty,[]),[0]));
  let writes = ref 0 in
  List.iter (fun y ->
    let p = native_frame_writer [0;1] y in
    let fuel = List.length (encode_binary_output y) in
    List.iter (fun tape ->
      let run = raw_run p tape fuel in
      expect "native output writer" (Option.bind run strict_decode_binary_output = Some y);
      incr writes
    ) (words [0;1] 6)
  ) (words [0;1;2;3] 3);
  let dynamic = ref 0 in
  List.iter (fun y ->
    List.iter (fun pad ->
      let tape = runtime_result_tape y pad in
      let cells = List.length tape + 2 in
      let raw = raw_run native_result_framer tape (8 * cells * cells) in
      expect "fixed dynamic result framer" (raw = Some (encode_binary_output y @ (0 :: pad)));
      incr dynamic
    ) [[]; [0]; [1;0]; [9;6;7]; [2;1;0]]
  ) (words [0;1;2;3] 4);
  List.iter (fun b ->
    expect "linked producer changes output with input"
      (Option.bind (raw_run linked_bit_result [b] 100) strict_decode_binary_output = Some [b])
  ) [0;1];
  let loop = {graph_start = 0; graph_rules =
    [{rule_state=0; rule_symbol=0; rule_next_state=0; rule_write_symbol=0; rule_direction=GoRight}]} in
  expect "link does not stop divergent producer"
    (raw_run (with_result_framer loop 1 10) [] 500 = None);
  expect "marker inside frame" (strict_decode_binary_output [1;0;2;0] = None);
  expect "padding after frame" (strict_decode_binary_output [1;0;1;0;2] = Some [1]);
  let comparisons = ref 0 in
  for n = 0 to 32 do
    for m = 0 to 32 do
      List.iter (fun tail ->
        let cells = unary_compare_input n m tail in
        let fuel = 8 * (n + m + 3) * (n + m + 3) in
        let result = native_run unary_comparator (native_initial unary_comparator cells) fuel in
        let expected_state = if n = m then 20 else 21 in
        expect "native unary comparator state and exact tape"
          (Option.map (fun last -> last.snap_state, tape_output last) result =
            Some (expected_state, 8 :: cells));
        incr comparisons
      ) [[]; [0]; [8;9]; [11;10;6;7;0]]
    done
  done;
  let row q a next symbol direction =
    {rule_state=q; rule_symbol=a; rule_next_state=next;
     rule_write_symbol=symbol; rule_direction=direction} in
  let first = row 2 3 4 10 GoLeft in
  let duplicate = row 2 3 6 20 GoRight in
  let other_state = row 5 3 5 2 GoLeft in
  let other_symbol = row 2 7 7 2 GoRight in
  let dispatches = ref 0 in
  List.iter (fun rules ->
    let p = {graph_start = 8; graph_rules = rules} in
    let input = encode_binary_input p [0; 2; 0; 11] in
    let cells = List.length input + 2 in
    let raw = match raw_run native_length_parser input (8 * cells * cells) with
      | Some (2 :: cells) -> cells
      | _ -> failwith "missing native parser anchor for tagged dispatch" in
    for q = 0 to 8 do
      for a = 0 to 8 do
        let expected = List.find_opt (fun r -> r.rule_state = q && r.rule_symbol = a) rules in
        expect "reference tagged dispatch agrees with ordered lookup"
          (dispatch_tagged_frame q a raw = Some expected);
        incr dispatches
      done
    done
  ) [[]; [first; duplicate]; [duplicate; first]; [other_state; other_symbol; first; duplicate]];
  let scans = ref 0 in
  List.iter (fun rules ->
    for q = 0 to 8 do
      for a = 0 to 8 do
        List.iter (fun tail ->
          let input = scan_input q a rules tail in
          let cells = List.length input + 2 in
          let expected = List.find_opt (fun r -> r.rule_state = q && r.rule_symbol = a) rules in
          let result = native_run native_rule_scanner (native_initial native_rule_scanner input)
            (8 * cells * cells) in
          let fields = Option.map (fun r ->
            [r.rule_next_state; r.rule_write_symbol; encode_direction r.rule_direction]) expected in
          expect "native scanner first match and payload"
            (Option.bind result observe_scanned_row = Some fields);
          incr scans
        ) [[]; [0;0]; [14;15;8;9;6;7;0]]
      done
    done
  ) [[]; [first]; [first; duplicate]; [duplicate; first];
     [other_state; other_symbol; first; duplicate]; [other_symbol; other_state]];
  let copies = ref 0 in
  List.iter (fun source ->
    List.iter (fun gap ->
      List.iter (fun out ->
        List.iter (fun sep ->
          let input = copy_payload sep source gap out in
          let cells = List.length input + List.length source + 2 in
          expect "native append-copy preserves source, gap and existing scratch"
            (raw_run tagged_block_copier input (8 * cells * cells) =
               Some (8 :: copy_payload sep source gap (out @ source)));
          incr copies
        ) [4;5;12]
      ) [[];[6;7;6]]
    ) [[];[4;5;6;7;9;12;14;15];[7;7;4;5]]
  ) (words [6;7] 5);
  let original_copies = ref 0 in
  List.iter (fun rules ->
    List.iter (fun x ->
      let p = {graph_start = if x = [] then 0 else 9; graph_rules = rules} in
      let input = encode_binary_input p x in
      let cells = 2 * List.length input + 4 in
      expect "fixed native parser-to-copy link on original query"
        (raw_run native_query_program_copy input (8 * cells * cells) =
           Some (copied_query_tape p x));
      incr original_copies
    ) (words [0;1;2;3] 3)
  ) [[]; [first]; [first;duplicate]; [other_state;other_symbol;duplicate]];
  let arranged_calls = ref 0 in
  let arranged_rules = [first; duplicate; other_state; other_symbol;
                         row 0 0 0 0 GoLeft; row 6 9 13 16 GoRight] in
  List.iter (fun r ->
    List.iter (fun q ->
      List.iter (fun a ->
        let source = row_arrange_input q a r in
        let cells = List.length source + 10 in
        let result = native_run native_arranged_row_dispatch
          (native_initial native_arranged_row_dispatch source) (12 * cells * cells) in
        let expected = if (r.rule_state, r.rule_symbol) = (q, a)
          then Some [r.rule_next_state; r.rule_write_symbol; encode_direction r.rule_direction]
          else None in
        expect "unarranged native row to action/absent"
          (Option.bind result observe_linked_row = Some expected);
        incr arranged_calls
      ) (List.sort_uniq compare [0;2;3;7;9;r.rule_symbol])
    ) (List.sort_uniq compare [0;1;2;5;6;r.rule_state])
  ) arranged_rules;
  let fed_calls = ref 0 in
  let rule_lists = [[]; [first]; [first; duplicate]; [duplicate; first];
                    [other_state; first]; [other_symbol; other_state; first];
                    arranged_rules] in
  List.iter (fun rules ->
    List.iter (fun q ->
      List.iter (fun a ->
        let source = feed_input q a rules in
        let cells = List.length source + 10 in
        let result = native_run native_feed_and_dispatch
          (native_initial native_feed_and_dispatch source) (12 * cells * cells) in
        let expected = match rules with
          | r::_ when (r.rule_state, r.rule_symbol) = (q, a) ->
            Some [r.rule_next_state; r.rule_write_symbol; encode_direction r.rule_direction]
          | _ -> None in
        expect "native first row feed to dispatch"
          (Option.bind result decode_feed_dispatch = Some expected);
        (match result with
         | None -> failwith "native feed did not halt"
         | Some state ->
           let rec prefix xs ys = match xs, ys with
             | [], _ -> true | x::xs, y::ys -> x = y && prefix xs ys | _ -> false in
           let raw = tape_output state in
           let retained = if rules = [] then source else List.rev (19 :: List.tl (List.rev source)) in
           expect "original rows preserved by feeder and scratch call" (prefix (8 :: retained) raw));
        incr fed_calls
      ) [0;3;7;9]
    ) [0;2;5;6]
  ) rule_lists;
  (* The long loop cases use the extracted transition with a first-rule
     index. Cross-check small cases against the unmodified evaluator as well. *)
  let lookup = Hashtbl.create 512 in
  List.iter (fun r ->
    let key = (r.rule_state, r.rule_symbol) in
    if not (Hashtbl.mem lookup key) then Hashtbl.add lookup key r
  ) native_rule_loop.graph_rules;
  let rec indexed_run state fuel =
    match Hashtbl.find_opt lookup (state.snap_state, state.snap_head) with
    | None -> Some state
    | Some _ when fuel = 0 -> None
    | Some rule -> indexed_run (rule_result state rule) (fuel - 1) in
  let table_loops = ref 0 in
  let rejected = row 0 0 99 40 GoLeft in
  let table_cases = rule_lists @ [
    [other_symbol; other_state; rejected; first; duplicate];
    [other_symbol; other_state; rejected; duplicate; first];
    List.init 8 (fun i -> row (i+1) 0 i 0 GoLeft) @ [first; duplicate];
    List.init 9 (fun i -> row 2 (i+10) i 0 GoRight);
  ] in
  List.iter (fun rules ->
    List.iter (fun (q,a) ->
      let source = feed_input q a rules in
      let cells = List.length source + 10 in
      let init = native_initial native_rule_loop source in
      let fuel = 100 * cells * cells in
      let result = indexed_run init fuel in
      if List.length rules <= 4 && a <= 3 then
        expect "native whole-table evaluator agrees with the indexed evaluator"
          (native_run native_rule_loop init fuel = result);
      let expected = List.find_opt (fun r -> (r.rule_state,r.rule_symbol) = (q,a)) rules in
      let fields = Option.map (fun r ->
        [r.rule_next_state; r.rule_write_symbol; encode_direction r.rule_direction]) expected in
      expect "native full raw-table lookup equals first match after retries"
        (Option.bind result decode_feed_dispatch = Some fields);
      expect "full lookup did not physically halt on a retry"
        (Option.map (fun s -> s.snap_state) result =
          Some (if expected = None then 70 else 1399));
      incr table_loops
    ) [(0,0);(2,3);(2,7);(5,3);(8,0);(9,4);(2,18)]
  ) table_cases;
  let retained_keys = ref 0 in
  let next_keys = ref 0 in
  let staged_actions = ref 0 in
  let side_cases = [[]; [0]; [1]; [0;0]; [3;0;7]] in
  List.iter (fun left ->
    List.iter (fun right ->
      List.iter (fun (q,a,next,b) ->
        List.iter (fun direction ->
          let initial = {snap_state=q; snap_head=a; snap_left=left; snap_right=right; snap_base=1} in
          let action = {rule_state=q; rule_symbol=a; rule_next_state=next;
                        rule_write_symbol=b; rule_direction=direction} in
          let input = staged_snapshot initial action in
          let expected = rule_result initial action in
          let remaining = 3 * List.length input + 20 in
          let result = native_run native_snapshot_action (native_initial native_snapshot_action input) remaining in
          expect "staged action exact encoded payload"
            (Option.map snapshot_action_observe result = Some (payload_of expected));
          expect "staged action decodes explicitly allocated blank cells"
            (Option.bind (Option.map snapshot_action_observe result) decode_snapshot_payload =
              Some (((expected.snap_state, expected.snap_left), expected.snap_head), expected.snap_right));
          let cells = List.length input + 20 in
          let next = raw_run staged_next_key_program (0 :: input) (8 * cells * cells) in
          expect "action, padding compaction, and key reader execute as one native graph"
            (Option.bind next observe_snapshot_key = Some (expected.snap_state, expected.snap_head));
          incr next_keys;
          let retained = raw_run staged_resume_program (0 :: input) (8 * cells * cells) in
          expect "resumed native graph preserves the next lookup key"
            (Option.bind retained observe_snapshot_key = Some (expected.snap_state, expected.snap_head));
          let rec suffix_after_marker = function
            | [] -> None
            | 29 :: rest -> Some rest
            | _ :: rest -> suffix_after_marker rest in
          let rec split_at_key rev_payload = function
            | [] -> None
            | 16 :: _ -> Some (List.rev rev_payload)
            | x :: xs -> split_at_key (x :: rev_payload) xs in
          let preserved = match Option.bind retained suffix_after_marker with
            | Some (8 :: rest) -> split_at_key [] rest
            | _ -> None in
          expect "native restoration exactly preserves the reusable configuration"
            (preserved = Some (payload_of expected));
          incr retained_keys;
          incr staged_actions
        ) [GoLeft;GoRight]
      ) [0,0,0,0; 2,0,6,3; 8,7,0,0; 4,2,17,13; 3,8,4,1]
    ) side_cases
  ) side_cases;
  let snapshot_keys = ref 0 in
  List.iter (fun left ->
    List.iter (fun right ->
      List.iter (fun (q,h) ->
        let payload = snapshot_payload q left h right in
        let cells = List.length payload + 3 in
        let raw = raw_run native_snapshot_key payload (12 * cells * cells) in
        expect "fixed native key reader extracts current state and head"
          (Option.bind raw observe_snapshot_key = Some (q,h));
        incr snapshot_keys
      ) [(0,0);(9,0);(0,9);(12,7);(7,12)]
    ) side_cases
  ) side_cases;
  let native_returns = ref 0 in
  let return_index = Hashtbl.create 512 in
  List.iter (fun r ->
    let key = (r.rule_state, r.rule_symbol) in
    if not (Hashtbl.mem return_index key) then Hashtbl.add return_index key r
  ) staged_return_program.graph_rules;
  let rec indexed_return state fuel =
    match Hashtbl.find_opt return_index (state.snap_state, state.snap_head) with
    | None -> Some state
    | Some _ when fuel = 0 -> None
    | Some rule -> indexed_return (rule_result state rule) (fuel - 1) in
  let rec strip_prefix prefix tape = match prefix, tape with
    | [], tape -> Some tape
    | a :: prefix, b :: tape when a = b -> strip_prefix prefix tape
    | _ -> None in
  let rec drop_padding = function 28 :: rest -> drop_padding rest | l -> l in
  let rec find_return = function
    | (31 | 32) :: _ as frame -> frame
    | _ :: rest -> find_return rest
    | [] -> [] in
  let staged_lookups = ref 0 in
  let small_sides = [[]; [0]; [2;0]] in
  let index = Hashtbl.create 512 in
  List.iter (fun r ->
    let key = (r.rule_state, r.rule_symbol) in
    if not (Hashtbl.mem index key) then Hashtbl.add index key r
  ) staged_lookup_program.graph_rules;
  let rec indexed_lookup state fuel =
    match Hashtbl.find_opt index (state.snap_state, state.snap_head) with
    | None -> Some state
    | Some _ when fuel = 0 -> None
    | Some rule -> indexed_lookup (rule_result state rule) (fuel - 1) in
  List.iter (fun left -> List.iter (fun right -> List.iter (fun direction ->
    let s = {snap_state=1; snap_head=2; snap_left=left; snap_right=right; snap_base=1} in
    let action = row 1 2 4 1 direction in
    let t = rule_result s action in
    let miss = row (t.snap_state + 1) t.snap_head 0 0 GoRight in
    let first = row t.snap_state t.snap_head 2 3 GoLeft in
    let duplicate = row t.snap_state t.snap_head 8 9 GoRight in
    let zero = row t.snap_state t.snap_head 0 0 direction in
    List.iter (fun rules ->
      let initial = cursor_snapshot (staged_lookup_entry s action rules [6;16;29;8]) 1 in
      let expected = List.find_opt (fun r -> (r.rule_state,r.rule_symbol) =
        (t.snap_state,t.snap_head)) rules in
      let fields = Option.map (fun r ->
        [r.rule_next_state; r.rule_write_symbol; encode_direction r.rule_direction]) expected in
      let result = indexed_lookup initial 80000 in
      if rules = [] then expect "indexed staged graph agrees with the evaluator"
        (native_run staged_lookup_program initial 80000 = result);
      expect "staged action executes into the actual next ordered lookup"
        (Option.bind result decode_staged_lookup = Some fields);
      expect "staged lookup reaches the matching or exhausted state"
        (Option.map (fun s -> s.snap_state) result =
          Some (if expected = None then 2070 else 3399));
      incr staged_lookups;
      let returned = indexed_return initial 80000 in
      if rules = [] then expect "indexed return agrees with the evaluator"
        (native_run staged_return_program initial 80000 = returned);
      (match returned with
      | Some frame ->
        expect "return resumes at a protected live configuration"
          (frame.snap_state = 1805 && frame.snap_head = 8);
        (match frame.snap_left with
        | 29 :: rear ->
          expect "original rule store survives lookup retries exactly"
            (drop_padding rear = (12 :: List.rev (raw_rule_cells rules) @ [8;6;16;29;8]))
        | _ -> failwith "missing live anchor");
        let actual_action = Option.map find_return (strip_prefix (payload_of t) frame.snap_right) in
        let expected_action = match expected with Some rule -> 31 :: return_action rule | None -> [32] in
        expect "native return preserves the configuration and prepares the chosen write direction"
          (actual_action = Some expected_action)
      | None -> failwith "native return did not stop at its checkpoint");
      incr native_returns
    ) [[]; [miss]; [miss;first;duplicate]; [duplicate;miss;first]; [zero;first]]
  ) [GoLeft;GoRight]) small_sides) small_sides;
  let assemble_cases = ref 0 in
  let repeated_cases = ref 0 in
  let mk_index p =
    let table = Hashtbl.create 512 in
    List.iter (fun r ->
      let key = (r.rule_state, r.rule_symbol) in
      if not (Hashtbl.mem table key) then Hashtbl.add table key r
    ) p.graph_rules;
    table in
  let assemble_index = mk_index native_assembly_only in
  let rounds_index = mk_index native_round_interpreter in
  let run_index ix s fuel =
    let rec loop s fuel entries =
      let entries = if s.snap_state = 216 then entries + 1 else entries in
      match Hashtbl.find_opt ix (s.snap_state, s.snap_head) with
      | None -> Some s, entries
      | Some _ when fuel = 0 -> None, entries
      | Some r -> loop (rule_result s r) (fuel - 1) entries in
    loop s fuel 0 in
  let rec build_actions s = function
    | [] -> []
    | (v,d) :: rest ->
      let rule = row s.snap_state s.snap_head (s.snap_state+1) v d in
      rule :: build_actions (rule_result s rule) rest in
  let shapes = [ []; [0]; [3;0] ] in
  List.iter (fun left -> List.iter (fun right -> List.iter (fun plan ->
    let s = {snap_state=0; snap_head=0; snap_left=left; snap_right=right; snap_base=1} in
    let actions = build_actions s plan in
    match actions with
    | seed :: chosen :: _ ->
      let distractor = row 12 0 0 0 GoRight in
      let rules = distractor :: actions @
        [row chosen.rule_state chosen.rule_symbol 0 0 GoRight] in
      let older = [6;16;29;8] in
      let input = cursor_snapshot (staged_lookup_entry s seed rules older) 1 in
      let returned = Option.get (indexed_return input 2000000) in
      let expected = rule_result s seed in
      (match fst (run_index assemble_index returned 400000) with
      | Some out ->
        expect "native assembly emits the exact next write-back frame"
          (out.snap_state = 216 && out.snap_head = 0
           && out.snap_right = (0 :: staged_snapshot expected chosen));
        expect "native assembly leaves only retired cells between frame and original rule bank"
          (drop_padding out.snap_left = (12 :: List.rev (raw_rule_cells rules) @ (8 :: older)))
      | None -> failwith "native assembler exceeded its budget");
      incr assemble_cases;
      let final = List.fold_left rule_result s actions in
      let run, entries = run_index rounds_index input 8000000 in
      (match run with
      | Some stop ->
        expect "same native machine applied all chosen actions before no match"
          (stop.snap_state = 4910 && stop.snap_head = 8 && entries = List.length actions);
        expect "multi-round result agrees with direct semantics and has an exhaustion marker"
          (Option.map find_return (strip_prefix (payload_of final) stop.snap_right) = Some [32])
      | None -> failwith (Printf.sprintf "native interpreter exceeded test budget (%d re-entries, %d actions)" entries (List.length actions)));
      incr repeated_cases
    | _ -> assert false
  ) [[0, GoLeft; 0, GoRight]; [3, GoRight; 2, GoRight; 1, GoLeft; 0, GoLeft];
       [0, GoLeft; 4, GoLeft; 0, GoRight; 2, GoRight; 0, GoLeft]]) shapes) shapes;
  let s = {snap_state=0; snap_head=0; snap_left=[]; snap_right=[]; snap_base=1} in
  let r0 = row 0 0 1 0 GoRight and r1 = row 1 0 0 0 GoLeft in
  let final_once = row 1 0 2 0 GoLeft in
  let tiny = cursor_snapshot (staged_lookup_entry s r0 [r0;final_once] []) 1 in
  let expected_tiny, calls = run_index rounds_index tiny 120000 in
  expect "unmodified evaluator executes the same two rounds and private exhaustion"
    (expected_tiny <> None && calls = 2
     && native_run native_round_interpreter tiny 120000 = expected_tiny);
  let div = cursor_snapshot (staged_lookup_entry s r0 [r0;r1] []) 1 in
  let stop, entries = run_index rounds_index div 200000 in
  expect "a known repeating program keeps executing through repeated re-entry"
    (stop = None && entries >= 8);
  let boot_cases = ref 0 in
  let boot_index = mk_index native_public_input_interpreter in
  let rec until_boot_ready state fuel =
    if state.snap_state = 30 then Some state
    else if fuel = 0 then None
    else match Hashtbl.find_opt boot_index (state.snap_state,state.snap_head) with
      | None -> None
      | Some rule -> until_boot_ready (rule_result state rule) (fuel-1) in
  let boot_inputs = [[]; [0]; [1;0]; [3;0;1]; [9;0;0]] in
  let boot_sources = [
    {graph_start=0; graph_rules=[]};
    {graph_start=9; graph_rules=[]};
    {graph_start=0; graph_rules=[row 1 0 2 0 GoLeft]};
    {graph_start=0; graph_rules=[row 0 0 1 1 GoRight]};
    {graph_start=4; graph_rules=[row 4 0 2 3 GoLeft; row 4 0 8 9 GoRight;
                                 row 2 0 3 0 GoRight; row 3 3 5 1 GoRight]};
    {graph_start=2; graph_rules=[row 2 0 3 2 GoRight; row 3 0 4 0 GoLeft;
                                 row 3 1 4 1 GoRight; row 4 2 5 0 GoRight]}
  ] in
  List.iter (fun p -> List.iter (fun data ->
    let initial = native_initial native_public_input_interpreter (encode_binary_input p data) in
    let reference = native_initial p data in
    (match until_boot_ready initial 1000000 with
     | Some b ->
       let expected_left = 29 :: 12 :: List.rev (raw_rule_cells p.graph_rules) @ [8;40] in
       expect "public bootstrap leaves canonical current state and allocated tape"
         (b.snap_head = 0 && b.snap_right = payload_of reference);
       expect "public bootstrap creates the raw rule bank without the program header"
         (Option.is_some (strip_prefix expected_left b.snap_left))
     | None -> failwith "raw public input did not reach the first key read");
    let expected = Option.get (native_run p reference 30) in
    (match fst (run_index boot_index initial 6000000) with
     | Some stop ->
       expect "public input runs to the correct native exhaustion checkpoint"
         (stop.snap_state = 4910 && stop.snap_head = 8 &&
          Option.map find_return (strip_prefix (payload_of expected) stop.snap_right) = Some [32])
     | None -> failwith "raw public input did not finish within the budget");
    incr boot_cases
  ) boot_inputs) boot_sources;
  let boot_div_source = {graph_start=0;graph_rules=[r0;r1]} in
  let boot_div = native_initial native_public_input_interpreter
    (encode_binary_input boot_div_source []) in
  let halt, cycles = run_index boot_index boot_div 200000 in
  expect "raw public input can start a repeating native graph"
    (halt = None && cycles >= 4);
  let full_index = mk_index native_public_interpreter in
  let output_cases = ref 0 in
  let output_cases_all = boot_sources @ [
    {graph_start=0; graph_rules=[row 0 0 1 0 GoLeft; row 1 0 2 0 GoLeft;
                                 row 2 0 3 0 GoRight; row 3 0 4 2 GoRight]};
    {graph_start=0; graph_rules=[row 0 0 1 2 GoRight; row 1 0 2 0 GoRight;
                                 row 2 0 3 0 GoRight; row 3 0 4 0 GoLeft]}
  ] in
  List.iter (fun p -> List.iter (fun data ->
    let ref_stop = Option.get (native_run p (native_initial p data) 60) in
    let want = tape_output ref_stop in
    let start = native_initial native_public_interpreter (encode_binary_input p data) in
    (match fst (run_index full_index start 10000000) with
     | Some stop ->
       let raw = tape_output stop in
       expect "public output halts only in the result framer"
         (stop.snap_state = 6707);
       expect "public frame starts at the actual left edge"
         (Option.is_some (strip_prefix (encode_binary_output want) raw));
       expect "strict decoder recovers every allocated source cell"
         (strict_decode_binary_output raw = Some want)
     | None -> failwith "input-to-output fixed graph did not finish");
    incr output_cases
  ) boot_inputs) output_cases_all;
  let halt_out, cycles_out = run_index full_index
    (native_initial native_public_interpreter (encode_binary_input boot_div_source [])) 200000 in
  expect "public output continuation cannot intercept a live repeating loop"
    (halt_out = None && cycles_out >= 4);
  let closed_index = mk_index closed_lookup_machine in
  let rf = ref 0 and inputs_written = ref 0 in
  let all_sources = output_cases_all @ [boot_div_source; {graph_start=3;
    graph_rules=[row 3 1 4 1 GoLeft; row 3 0 3 0 GoRight]}] in
  List.iter (fun p ->
    let has_initial_rule = Hashtbl.mem (mk_index p) (p.graph_start,0) in
    let code = standard_closed_graph_code p in
    let actual,_ = run_index closed_index (native_initial closed_lookup_machine code) 4000000 in
    (match actual with
      | Some end_s -> expect "raw singleton verdict uses first standard-code lookup"
          (end_s.snap_state = (if has_initial_rule then 6801 else 6802))
      | None -> failwith "raw singleton finite graph failed to return a verdict");
    incr rf
  ) all_sources;
  List.iter (fun p -> List.iter (fun x ->
    let wrapped = specialize_closed_graph p x in
    let old = native_run p (native_initial p x) 50 in
    let new_ = native_run wrapped (native_initial wrapped []) (3 * List.length x + 55) in
    expect "literal specialization keeps the original result and finite-run behavior"
      (Option.map tape_output old = Option.map tape_output new_);
    incr inputs_written
  ) boot_inputs) all_sources;
  let handoff_cases = ref 0 in
  List.iter (fun p -> List.iter (fun data -> List.iter (fun d ->
    let sigma = [0;1;2;3;4;9] in
    let h = halt_handoff p sigma d in
    let entry = graph_sink p in
    (* A live continuation at the checkpoint and a deliberately conflicting
       lower-priority rule exercise both sides of the boundary. *)
    let appended = attach_handoff p sigma d
      (row p.graph_start 0 entry 9 GoLeft ::
       List.map (fun a -> row entry a (entry+1) a GoRight) sigma) in
    for k = 0 to 12 do
      let want = Option.map (fun s ->
        rule_result s (row s.snap_state s.snap_head entry s.snap_head d))
        (native_run p (native_initial p data) k) in
      expect "halt handoff executes exactly one extra rule and preserves the symbol"
        (native_run h (native_initial h data) (k+1) = want);
      expect "appended code cannot intercept before the real trigger halt"
        (inspect_checkpoint appended entry (native_initial appended data) (k+1) = want);
      let post = Option.map (fun t ->
        rule_result t (row entry t.snap_head (entry+1) t.snap_head GoRight)) want in
      expect "real continuation executes only after the handoff"
        (native_run appended (native_initial appended data) (k+2) = post);
      incr handoff_cases
    done
  ) [GoLeft;GoRight]) boot_inputs) all_sources;
  let rec all_tapes n =
    if n = 0 then [[]] else
    let rest = all_tapes (n-1) in
    [] :: List.concat_map (fun a -> List.map (fun r -> a::r) rest) [0;1;2] in
  let seals = ref 0 in
  List.iter (fun raw -> List.iter (fun scratch ->
    expect "scratch past an invalid-byte seal cannot repair a truncated frame"
      (strict_decode_binary_output (sealed_tape raw scratch) =
       strict_decode_binary_output raw);
    incr seals) (all_tapes 2)) (all_tapes 5);
  let folding_cases = ref 0 and folding_loops = ref 0 in
  let bank = output_cases_all @
    List.map (fun moves ->
      {graph_start=0; graph_rules=List.concat (List.mapi (fun q d ->
        List.init 4 (fun a -> row q a (q+1) ((a+q+1) mod 4) d)) moves)})
    (words [GoLeft; GoRight] 5) in
  let rec drop n xs =
    if n=0 then xs else match xs with [] -> failwith "lost protected suffix"
    | _::tl -> drop (n-1) tl in
  let original_head phys =
    let q = phys.snap_state/4 in
    q, (if phys.snap_state mod 2=0 then fold_low 4 phys.snap_head else fold_high 4 phys.snap_head) in
  let run_fold p runtime want fuel =
    let machine = booted_fold p 4 in
    let idx = mk_index machine in
    let gate = fold_boot_state p in
    let rec run s k =
      if s.snap_state < gate then (
        expect "physical cursor does not enter protected suffix" (s.snap_base <= 1);
        let gap = (1-s.snap_base)/2 in
        expect "protected runtime remains byte-for-byte identical"
          (drop gap s.snap_right = runtime);
        expect "the origin flag agrees with the physical boundary"
          (fold_mark s.snap_head = (gap=0))
      );
      match Hashtbl.find_opt idx (s.snap_state,s.snap_head) with
      | None ->
        expect "terminal folded configuration matches the source state/head"
          (want = Some (original_head s));
        let release = fold_release 4 10000 10001 in
        let released = native_run release {s with snap_state=10000} 100 in
        let head,tail = match runtime with [] -> 0,[] | a::r -> a,r in
        expect "release enters the unchanged arbitrary input"
          (Option.map (fun t -> t.snap_state,t.snap_head,t.snap_right) released =
           Some (10001,head,tail))
      | Some r when k>0 -> run (rule_result s r) (k-1)
      | Some _ -> expect "live source reaches fuel exhaustion without false halt" (want=None)
    in run (native_initial machine runtime) fuel in
  let protected = [[];[0];[1;0;1];[7;32;999];[99;3;4;0;2]] in
  List.iter (fun p -> List.iter (fun word ->
    let want = Option.map (fun s -> s.snap_state,s.snap_head)
      (native_run p (native_initial p []) 30) in
    run_fold p word want 60;
    incr folding_cases
  ) protected) bank;
  List.iter (fun word ->
    run_fold boot_div_source word None 80; incr folding_loops) protected;
  let linked_releases = ref 0 in
  List.iter (fun p ->
    let m = isolated_release p 2 in
    let end_q = graph_sink (booted_fold p 2) + 1 in
    let idx = mk_index m in
    List.iter (fun word ->
      let halted = Option.is_some (native_run p (native_initial p []) 30) in
      let actual,_ = run_index idx (native_initial m word) 100 in
      let h,t = match word with [] -> 0,[] | a::r -> a,r in
      expect "the linked finite trigger only releases the original input after halting"
        (Option.map (fun s -> s.snap_state,s.snap_head,s.snap_right) actual =
          if halted then Some (end_q,h,t) else None);
      incr linked_releases) protected
  ) [
    {graph_start=0; graph_rules=[]};
    {graph_start=0; graph_rules=[row 0 0 1 1 GoRight]};
    {graph_start=0; graph_rules=[row 0 0 1 1 GoLeft; row 1 0 2 1 GoRight;
                                 row 2 1 3 0 GoRight]};
    boot_div_source
  ];
  let projected_steps = ref 0 in
  let rec strip_blanks = function 0::rest -> strip_blanks rest | l -> l in
  let norm l = List.rev (strip_blanks (List.rev l)) in
  let observable_config s =
    s.snap_state, norm s.snap_left, s.snap_head, norm s.snap_right in
  let halves = [[]; [0,0]; [1,2]; [2,1;0,3]; [0,0;1,0;3,2]] in
  List.iter (fun direction -> List.iter (fun write ->
    let source = {graph_start=0; graph_rules=List.init 4 (fun a -> row 0 a 1 write direction)} in
    let compiled = folded_trigger source 4 in
    List.iter (fun side -> List.iter (fun far -> List.iter (fun near ->
      List.iter (fun pair -> List.iter (fun runtime ->
        let l = {layout_state=0; layout_side=side; layout_far=far; layout_cell=pair;
                 layout_near=near; layout_base=1-2*(List.length near)} in
        let original = layout_source l in
        let r = row 0 original.snap_head 1 write direction in
        let planned = layout_tick l r in
        let a = layout_native 4 runtime l and b = layout_native 4 runtime planned in
        let away = if side then direction=GoLeft else direction=GoRight in
        let n = if (not away) && near=[] then 2 else 1 in
        expect "one source rule yields exactly one or two physical steps"
          (physical_prefix compiled n a = Some b);
        expect "logical simulation differs at most by trailing blanks on each half"
          (observable_config (layout_source planned) = observable_config (rule_result original r));
        incr projected_steps
      ) [[]; [0;1]; [99;0;99]]) [0,0; 1,2; 0,3; 3,0]
    ) halves) halves) [false;true]
  ) [0;1;2;3]) [GoLeft;GoRight];
  let exact_windows = ref 0 and entries = ref 0 in
  let sides = [[]; [0]; [3;0]; [9;2]] in
  let pads = [[]; [0]; [2;1;7]; [11;8]] in
  let cap = 12 in
  List.iter (fun d -> List.iter (fun write ->
    let p = {graph_start=0; graph_rules=List.init 4 (fun a -> row 0 a 1 write d)} in
    let m = witness_window p cap in
    List.iter (fun a -> List.iter (fun l -> List.iter (fun r ->
      let source = {snap_state=0; snap_head=a; snap_left=l; snap_right=r; snap_base=1} in
      let action = row 0 a 1 write d in
      List.iter (fun lp -> List.iter (fun rp ->
        let start = window_image lp rp 10 source in
        let expected = rule_result source action in
        let want = window_image (window_left_rest source lp action)
          (window_right_rest source rp action) 10 expected in
        let n = if (d=GoLeft && l=[]) || (d=GoRight && r=[]) then 3 else 1 in
        expect "actual window guards extend exactly one logical blank"
          (physical_prefix m n start = Some want);
        expect "window output preserves allocated zeros and excludes all old scratch"
          (read_window_result want = Some (tape_output expected));
        incr exact_windows
      ) pads) pads
    ) sides) sides) [0;1;2;3]
  ) [0;1;2;3]) [GoLeft;GoRight];
  List.iter (fun p ->
    let base = graph_sink (witness_window p cap) in
    let m = entered_window p cap base in
    let index = mk_index m in
    List.iter (fun bits -> List.iter (fun scratch ->
      let x = witness_wire bits in
      let h,r = match x with [] -> 0,[] | a::rest -> a,rest in
      let released = {snap_state=base;snap_left=7::scratch;snap_head=h;snap_right=r;snap_base=3} in
      let want = Option.map tape_output (native_run p (native_initial p x) 100) in
      let finish,_ = run_index index released 200 in
      expect "actual entry transcodes then runs the exact target"
        (Option.bind finish read_window_result = want &&
         Option.is_some finish = Option.is_some want);
      incr entries
    ) pads) (words [false;true] 4)
  ) (output_cases_all @ [boot_div_source]);
  let complete_waits = ref 0 in
  let empty = {graph_start=0;graph_rules=[]} in
  let moving = {graph_start=0;graph_rules=[row 0 0 1 1 GoLeft; row 1 0 2 1 GoRight]} in
  let input_target = {graph_start=10;graph_rules=[
    row 10 0 11 1 GoRight; row 11 0 12 0 GoLeft;
    row 11 1 12 1 GoLeft; row 11 2 12 0 GoLeft]} in
  List.iter (fun trigger_source ->
    let b = 2 in
    let trigger = isolated_release trigger_source b in
    let checkpoint = graph_sink (booted_fold trigger_source b) + 1 in
    let fires = Option.is_some (native_run trigger_source (native_initial trigger_source []) 30) in
    List.iter (fun target ->
      let m = wait_for_target trigger checkpoint target 8 in
      let ix = mk_index m in
      List.iter (fun bits ->
        let x = witness_wire bits in
        let want = if fires then Option.map tape_output (native_run target (native_initial target x) 30) else None in
        let terminal,_ = run_index ix (native_initial m x) 200 in
        expect "linked trigger and target return the original target's exact guarded contents"
          (Option.bind terminal read_window_result = want && Option.is_some terminal = Option.is_some want);
        incr complete_waits
      ) (words [false;true] 3)
    ) [empty;input_target;boot_div_source]
  ) [empty;moving;boot_div_source];
  let public_waits = ref 0 in
  let truncated = {graph_start=0;graph_rules=[row 0 0 1 1 GoRight]} in
  let valid = {graph_start=0;graph_rules=[row 0 0 1 1 GoRight;row 1 0 2 0 GoRight]} in
  List.iter (fun trigger_source ->
    let trigger = isolated_release trigger_source 2 in
    let checkpoint = graph_sink (booted_fold trigger_source 2)+1 in
    let fires = Option.is_some (native_run trigger_source (native_initial trigger_source []) 20) in
    List.iter (fun target ->
      let logical = wait_for_target trigger checkpoint target 8 in
      let m = publish_attached (public_envelope logical) (publish_cap logical) in
      let index = mk_index m in
      List.iter (fun bits ->
        let wire = witness_wire bits in
        let ref_out = if fires then Option.map tape_output
          (native_run target (native_initial target wire) 40) else None in
        let got,_ = run_index index (native_initial m wire) 20000 in
        expect "publisher cannot halt early when trigger/target is still running"
          (Option.is_some got = Option.is_some ref_out);
        (match got,ref_out with
        | Some last,Some raw ->
          let physical = tape_output last in
          expect "strict public output begins at the actual physical left edge"
            (Option.is_some (strip_prefix (List.map clamp_bit raw @ [2]) physical));
          expect "strict output including truncated/invalid frames is unchanged"
            (strict_decode_binary_output physical = strict_decode_binary_output raw)
        | None,None -> () | _ -> assert false);
        incr public_waits
      ) (words [false;true] 2)
    ) [truncated;valid;boot_div_source]
  ) [empty;moving;boot_div_source];
  let prefix_runs=ref 0 and compiler_rows=ref 0 and code_cases=ref 0 and len_fields=ref 0 in
  List.iter (fun p -> List.iter (fun literal -> List.iter (fun x ->
    let m = literal_prefix_program p literal in
    let original = raw_run p (literal_prefix_payload literal x) 50 in
    let actual = raw_run m x (52+List.length literal) in
    expect "literal preloader preserves an arbitrary untouched input suffix" (actual=original);
    incr prefix_runs
  ) [[];[0];[9;0;1];[2;0;2]]) [[];[0];[1;2];[6;0;7]])
    (output_cases_all@[boot_div_source]);
  let index = mk_index native_row_stream in
  List.iter (fun q -> List.iter (fun bits -> List.iter (fun prior ->
    let actual,_ = run_index index (native_initial native_row_stream (row_stream_input q bits prior)) 2000000 in
    let generated = prior @ stream_literal_tags q bits in
    expect "row stream emits every standard row and no extra rows"
      (Option.map (fun t->t.snap_state,t.snap_head::t.snap_right) actual =
       Some (1010,if generated=[] then [0] else generated));
    incr compiler_rows
  ) [[];[6;7];[7;7;6;8]]) (words [false;true] 4)) [0;1;5;12;33];
  List.iter (fun p -> List.iter (fun bits ->
    let m = literal_prefix_program p (1 :: witness_wire bits) in
    let bytes = specialized_code_header p bits @ specialized_fixed_prefix p @
      List.map bit_of_tag (stream_literal_tags (graph_sink p + 1) (List.rev bits)) @
      specialized_fixed_finish p bits in
    expect "specializer fields, lengths and framing equal the standard code"
      (bytes=encode_binary_input m [] && strict_read_binary_query bytes=Some((m,[]),[]));
    incr code_cases
  ) (words [false;true] 4)) output_cases_all;
  let header_index = mk_index length_header_machine in
  List.iter (fun n -> List.iter (fun old ->
    let tally = List.init n (fun _ -> 6) in
    let init = tally @ [8] @ old @ [6;6] in
    let s={snap_state=0;snap_left=[9];snap_head=List.hd init;snap_right=List.tl init;snap_base=3} in
    let terminal,_ = run_index header_index s 2000000 in
    let wanted = tally @ [8] @ old @ List.init (2+5*n) (fun _->6) @ [7] in
    expect "native length header appends 2+5*n unary strokes and returns the tally unchanged"
      (Option.map (fun t -> t.snap_state,t.snap_left,t.snap_head::t.snap_right) terminal =
        Some (14,[9],wanted));
    incr len_fields
  ) [[];[7];[6;7;6;7]]) [0;1;2;7;18;39];
  let prepared_codes=ref 0 and actual_codes=ref 0 in
  List.iter (fun p ->
    let stage = code_assembler p.graph_start in
    let stage_index = mk_index stage in
    let exact = native_binary_specializer p in
    let exact_index = mk_index exact in
    let check desired actual =
      let expected = encode_binary_input desired [] in
      match actual with
      | Some s ->
        let tape = tape_output s in
        expect "physically published program begins with the exact standard binary code and seal"
          (Option.is_some (strip_prefix (expected@[2]) tape));
        expect "actual published bytes strict-parse into exactly the reference specialized program"
          (match strict_read_binary_query tape with
           | Some ((got,[]),2::_) -> got=desired | _ -> false)
      | None -> failwith "specialization compiler did not terminate within fuel" in
    List.iter (fun bits ->
      let reference = literal_prefix_program p (1::witness_wire bits) in
      let prepared,_ = run_index stage_index (native_initial stage (prepared_assembly_input p bits)) 2000000 in
      check reference prepared; incr prepared_codes;
      let reference' = literal_prefix_program p (1::witness_wire (List.rev bits)) in
      let actual,_ = run_index exact_index (native_initial exact (witness_wire bits)) 4000000 in
      check reference' actual; incr actual_codes
    ) (words [false;true] 3)
  ) [empty; moving; boot_div_source];
  let handoffs = ref 0 and loops = ref 0 in
  List.iter (fun skeleton -> List.iter (fun bits ->
    let expected = encode_binary_input
      (literal_prefix_program skeleton (1::witness_wire (List.rev bits))) [] in
    (* Cross both guards: consume logical blanks at the left, every exact
       input bit (including zero), and logical blanks beyond the right seal. *)
    let left_probe = [row 0 0 1 19 GoLeft; row 1 0 2 21 GoLeft;
                      row 2 0 3 22 GoRight; row 3 21 4 21 GoRight;
                      row 4 19 5 19 GoRight] in
    let field = List.mapi (fun i a -> row (5+i) a (6+i) a GoRight) expected in
    let q = 5 + List.length expected in
    let finish = [row q 0 (q+1) 39 GoRight; row (q+1) 0 (q+2) 41 GoRight] in
    let decider = {graph_start=0;graph_rules=left_probe @ field @ finish} in
    let runner = specialization_runner skeleton decider in
    let shift = specialization_decider_shift skeleton in
    let terminal,_ = run_index (mk_index runner) (native_initial runner (witness_wire bits)) 4000000 in
    let reference,_ = run_index (mk_index decider) (native_initial decider expected) 100000 in
    expect "native specialization handoff passes every exact bit and neither guard nor scratch"
      (match terminal,reference with
       | Some t,Some r -> r.snap_state=q+2 && t.snap_state=shift+3*r.snap_state
                         && read_window_result t=Some (tape_output r)
       | _ -> false);
    incr handoffs;
    if List.length bits <= 1 then (
      let diverge = {decider with graph_rules=decider.graph_rules @ [row (q+2) 0 (q+2) 0 GoRight]} in
      let runner = specialization_runner skeleton diverge in
      let ix = mk_index runner in
      let rec reach_loop fuel s =
        if s.snap_state = shift+3*(q+2) then Some s
        else if fuel = 0 then None
        else match Hashtbl.find_opt ix (s.snap_state,s.snap_head) with
             | None -> None | Some r -> reach_loop (fuel-1) (rule_result s r) in
      let reached = reach_loop 4000000 (native_initial runner (witness_wire bits)) in
      expect "physically linked decider reaches the loop and does not stop thereafter"
        (match reached with Some s -> fst (run_index ix s 256)=None | None -> false);
      incr loops)
  ) (words [false;true] 3)) [empty; moving; boot_div_source];
  let runtime_releases = ref 0 and runtime_waits = ref 0 and literal_waits = ref 0 in
  let conditional_trigger = {graph_start=0; graph_rules=[
    row 0 0 1 2 GoRight;
    row 1 1 2 3 GoRight;
    row 2 0 3 4 GoLeft;
    row 2 1 6 1 GoRight;
    row 3 3 4 3 GoLeft;
    row 4 2 5 2 GoLeft;
    row 6 0 6 0 GoRight;
    row 6 1 6 1 GoRight;
  ]} in
  List.iter (fun trigger ->
    let source = mk_index trigger in
    let cap = runtime_trigger_bound trigger in
    let release = runtime_isolated_trigger trigger cap in
    let ri = mk_index release in
    let wait = runtime_wait trigger moving in
    let wi = mk_index wait in
    let ti = mk_index moving in
    List.iter (fun trigger_bits ->
      let source_halts = Option.is_some (fst (run_index source
        (native_initial trigger (trigger_wire_bits trigger_bits)) 400)) in
      List.iter (fun suffix ->
        let x = witness_wire suffix in
        let wire = runtime_trigger_word trigger_bits x in
        let reference,_ = run_index ti (native_initial moving x) 100 in
        let wanted = if source_halts then Option.map tape_output reference else None in
        let actual,_ = run_index ri (native_initial release wire) 3000 in
        expect "dynamic trigger releases the exact runtime suffix iff the source halts"
          (match actual,source_halts with
           | None,false -> true
           | Some s,true -> s.snap_state=runtime_release_control trigger cap
              && (s.snap_head,s.snap_right)=(match x with [] -> (0,[]) | a::xs -> (a,xs))
           | _ -> false);
        incr runtime_releases;
        let obtained,_ = run_index wi (native_initial wait wire) 6000 in
        expect "fixed runtime wait preserves the target's exact internal observation"
          ((Option.bind obtained read_window_result)=wanted && Option.is_some obtained=Option.is_some wanted);
        incr runtime_waits;
        let literal = 1::witness_wire (List.rev trigger_bits) in
        let specialized = literal_prefix_program wait literal in
        let specialized_run,_ = run_index (mk_index specialized) (native_initial specialized x) 6000 in
        expect "the literal specialization used by the code generator enters the same wait"
          ((Option.bind specialized_run read_window_result)=wanted &&
           Option.is_some specialized_run=Option.is_some wanted);
        incr literal_waits
      ) (words [false;true] 2)
    ) (words [false;true] 3)
  ) [empty; conditional_trigger];
  let runtime_published = ref 0 in
  List.iter (fun trigger ->
    let run_trigger = mk_index trigger in
    List.iter (fun target ->
      let m = public_runtime_wait trigger target in
      let ix = mk_index m and ti = mk_index target in
      List.iter (fun tb -> List.iter (fun rb ->
        let x = witness_wire rb in
        let fires = Option.is_some (fst (run_index run_trigger
          (native_initial trigger (trigger_wire_bits tb)) 100)) in
        let raw = if fires then Option.map tape_output (fst (run_index ti (native_initial target x) 100)) else None in
        let observed,_ = run_index ix (native_initial m (runtime_trigger_word tb x)) 150000 in
        expect "runtime public gate reaches physical publication exactly when target and trigger halt"
          (Option.is_some observed=Option.is_some raw);
        (match observed,raw with
         | Some final,Some expected ->
           let physical = tape_output final in
           expect "runtime public gate frames at the true left edge before its work tape"
             (Option.is_some (strip_prefix (List.map clamp_bit expected@[2]) physical) &&
              strict_decode_binary_output physical=strict_decode_binary_output expected)
         | None,None -> () | _ -> assert false);
        incr runtime_published
      ) (words [false;true] 1)) (words [false;true] 2)
    ) [truncated;valid;boot_div_source]
  ) [empty;conditional_trigger];
  Printf.printf "PASS %d runtime gates with public physical publication\n" !runtime_published;
  let self_words = ref 0 and canonical_self = ref 0 and self_handoffs = ref 0 in
  let self_encoder = mk_index self_query_encoder in
  let checked_encoding wire want =
    let last,_ = run_index self_encoder (native_initial self_query_encoder wire) 400000 in
    expect "self framing writes all four fields to the exact right edge"
      (match last with Some s -> s.snap_state=self_query_exit && s.snap_head=8
                                && List.hd s.snap_left=3 && s.snap_right=want
                      | None -> false) in
  List.iter (fun bits ->
    checked_encoding (1::witness_wire bits) (self_query_word bits);
    incr self_words
  ) (words [false;true] 6);
  List.iter (fun program ->
    let self = graph_self_code program in
    let desired = standard_trigger_query_wire (program,self) in
    checked_encoding self desired; incr canonical_self;
    let scan = List.mapi (fun i a -> row (5+i) a (6+i) a GoRight) desired in
    let q = 5+List.length desired in
    let edges = [row 0 0 1 19 GoLeft; row 1 0 2 21 GoLeft;
                 row 2 0 3 22 GoRight; row 3 21 4 21 GoRight; row 4 19 5 19 GoRight] in
    let end_check = [row q 0 (q+1) 39 GoRight; row (q+1) 0 (q+2) 41 GoRight] in
    let d = {graph_start=0; graph_rules=edges @ scan @ end_check} in
    let actual_machine = with_standard_query_on_self_code d in
    let source,_ = run_index (mk_index d) (native_initial d desired) 400000 in
    let actual,_ = run_index (mk_index actual_machine) (native_initial actual_machine self) 1000000 in
    expect "the exact diagonal word becomes the decider's whole logical input"
      (match actual,source with
       | Some a,Some b -> b.snap_state=q+2 && a.snap_state=self_consumer_shift+3*b.snap_state
                           && read_window_result a=Some(tape_output b)
       | _ -> false);
    incr self_handoffs
  ) [empty; moving; input_target; conditional_trigger; boot_div_source];
  Printf.printf "PASS %d native self words, %d canonical self queries and %d exact self-query decider handoffs\n"
    !self_words !canonical_self !self_handoffs;
  Printf.printf "PASS %d runtime-trigger releases, %d fixed wait executions and %d literal wait specializations\n"
    !runtime_releases !runtime_waits !literal_waits;
  Printf.printf "PASS %d exact compiler-to-decider handoffs and %d bounded divergence checks\n"
    !handoffs !loops;
  Printf.printf "PASS %d native prepared-bank assemblies and %d complete native specialization outputs\n"
    !prepared_codes !actual_codes;
  Printf.printf "PASS %d exact literal preloaders, %d native row streams, %d standard-code decompositions and %d native length fields\n"
    !prefix_runs !compiler_rows !code_cases !len_fields;
  Printf.printf "PASS %d physical-prefix strict public wait cases\n" !public_waits;
  Printf.printf "PASS %d actual linked trigger / target / exact internal observation cases\n" !complete_waits;
  Printf.printf "PASS %d exact window transition cases and %d linked witness-entry executions\n"
    !exact_windows !entries;
  Printf.printf "PASS %d exact folded physical-step and projected source-step cases\n" !projected_steps;
  Printf.printf "PASS %d actual linked boot / folded trigger / release cases\n" !linked_releases;
  Printf.printf "PASS %d folded trigger / protected release cases and %d repeating traces\n"
    !folding_cases !folding_loops;
  Printf.printf "PASS %d strict output-seal cases including invalid / truncated frames\n" !seals;
  Printf.printf "PASS %d exact native halt-handoff / append checkpoint cases\n" !handoff_cases;
  Printf.printf "PASS %d raw singleton standard-code finite graph cases and %d literal specializations\n"
    !rf !inputs_written;
  Printf.printf "PASS %d full public input/output executions and one repeating execution\n" !output_cases;
  Printf.printf "PASS %d query/retagger cases, %d native length parser cases, %d framed writer cases, %d dynamic framer cases, 3 native link cases, 3 marker/EOF checks, %d native comparisons, %d reference dispatch cases, %d native scan cases, %d native block copies, %d original-query copies, %d linked unarranged-row cases, %d fed raw-table calls, %d whole-table native loops, %d staged native actions, %d native snapshot keys, %d physically linked next keys, %d reusable native configurations, %d staged-to-lookup runs, %d physical lookup returns, %d exact assemblies, %d multi-round executions, 1 direct two-round check, 1 repeating run, %d public-input executions, 1 public-input repeating run\n"
    !counts !parses !writes !dynamic !comparisons !dispatches !scans !copies !original_copies
    !arranged_calls !fed_calls !table_loops !staged_actions !snapshot_keys !next_keys !retained_keys !staged_lookups !native_returns !assemble_cases !repeated_cases !boot_cases

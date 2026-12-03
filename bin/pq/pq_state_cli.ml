(* Local experimental verifier. Its caller independently provisions both the
   exact program artifact and the full certified PSTC public statement. *)
open Cairovm

let read_bounded file limit =
  In_channel.with_open_bin file (fun ic ->
    let length = in_channel_length ic in
    if length > limit then failwith ("input too large: " ^ file);
    really_input_string ic length)

type witness_format = Sequential | Forest

let check ~algorithm ~builtin format program_file pin input_file statement_file budget =
  let expected = read_bounded statement_file 110 in
  let descriptor = "PSTC\000\001\000" ^ String.make 1 (Char.chr algorithm) ^ "\000\032\001\000\000\001" in
  if String.length expected <> 110 || not (String.starts_with ~prefix:descriptor expected) then
    failwith "expected a full state statement for this fixed suite";
  if budget <= 0 then failwith "step limit must be positive";
  (* Hash and parse the same local snapshot, including all executable hints. *)
  let artifact = read_bounded program_file (128 lsl 20) in
  let digest = String.to_seq (Sha256.digest artifact)
    |> Seq.map (fun c -> Printf.sprintf "%02x" (Char.code c))
    |> List.of_seq |> String.concat "" in
  if pin <> digest then failwith "state program SHA-256 mismatch";
  let program = Program.load_bytes artifact in
  let format_name, required_builtins, witness_limit = match format with
    | Sequential -> "sequential", ["output"; "range_check"; "keccak"; builtin], (8 lsl 20) + 118
    | Forest -> "forest", ["output"; "range_check"; builtin], 65536 in
  if program.builtins <> required_builtins then
    failwith "unexpected fixed-suite state program builtins";
  let input = read_bounded input_file witness_limit in
  let consumed = ref false in
  let register, compile_hint = Hints.extend () in
  register Pq_input.hint (fun ctx vm ->
    if !consumed then failwith "state input hint executed twice";
    consumed := true;
    Pq_input.assign vm ctx input);
  let layout = "perseverance_" ^ builtin in
  let runner = Runner.initialize ~compile_hint {Cairo_run.default_config with layout} program in
  Cpu.run ~stop:(runner.end_seg, 0) ~steps:budget runner.vm runner.hints;
  if runner.vm.pc_seg <> runner.end_seg || runner.vm.pc <> 0 then failwith "state step limit exhausted";
  if not !consumed then failwith "state verifier did not read its input";
  Finalize.end_run runner ~secure:true ~allow_missing:false;
  let pos = ref 0 in
  Artifacts.iter_output_lines runner (fun word ->
    if !pos >= 110 || word <> string_of_int (Char.code expected.[!pos]) then
      failwith "state statement mismatch";
    incr pos);
  if !pos <> 110 then failwith "incomplete state statement";
  print_endline (Yojson.Safe.to_string
    (`Assoc ["witness_format", `String format_name; "layout", `String layout; "program_sha256", `String digest;
             "steps", `Int runner.vm.steps; "public_bytes", `Int !pos]))

let main ~algorithm ~builtin =
  let run format program pin input expected steps =
    try check ~algorithm ~builtin format program pin input expected (int_of_string steps)
    with exn -> prerr_endline (Printexc.to_string exn); exit 1 in
  match Array.to_list Sys.argv with
  | [_; program; pin; input; expected; steps] -> run Sequential program pin input expected steps
  | [_; "--forest"; program; pin; input; expected; steps] -> run Forest program pin input expected steps
  | _ -> prerr_endline "usage: FIXED_SUITE_CHECKER [--forest] PROGRAM TRUSTED_SHA256 STATE_INPUT EXPECTED_110_BYTES MAX_STEPS";
      exit 2

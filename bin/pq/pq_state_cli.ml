(* Local experimental verifier. Its caller independently provisions both the
   exact program artifact and the full certified PSTC public statement. *)
open Cairovm

let read_bounded file limit =
  In_channel.with_open_bin file (fun ic ->
    let length = in_channel_length ic in
    if length > limit then failwith ("input too large: " ^ file);
    really_input_string ic length)

type witness_format = Sequential | Forest | Signed_declaration

let hex data =
  String.to_seq data |> Seq.map (fun c -> Printf.sprintf "%02x" (Char.code c))
  |> List.of_seq |> String.concat ""

let check_sections expected descriptor =
  (* 142 transaction bytes, 110 state bytes, 94 declaration-join bytes. *)
  let slice start length = String.sub expected start length in
  if slice 142 14 <> descriptor || slice 252 14 <> descriptor then
    failwith "declaration statements use different suites";
  if slice 62 48 <> slice 266 48 || slice 188 32 <> slice 314 32 then
    failwith "declaration join disagrees with the transaction or state statement"

let compact_limit = 461 + (1 lsl 20)

type verifier = {
  format : witness_format;
  format_name : string;
  public_size : int;
  witness_limit : int;
  layout : string;
  digest : string;
  program : Program.t;
}

let public_size = function Signed_declaration -> 346 | Sequential | Forest -> 110

let validate_public algorithm format expected =
  let descriptor = "PSTC\000\001\000" ^ String.make 1 (Char.chr algorithm) ^ "\000\032\001\000\000\001" in
  if String.length expected <> public_size format || not (String.starts_with ~prefix:descriptor expected) then
    failwith "expected a full state statement for this fixed suite";
  if format = Signed_declaration then check_sections expected descriptor

let prepare ~algorithm ~builtin format program_file pin =
  (* Hash and parse the same local snapshot, including all executable hints. *)
  let artifact = read_bounded program_file (128 lsl 20) in
  let digest = hex (Sha256.digest artifact) in
  if pin <> digest then failwith "state program SHA-256 mismatch";
  let program = Program.load_bytes artifact in
  let format_name, required_builtins, witness_limit = match format with
    | Sequential -> "sequential", ["output"; "range_check"; "keccak"; builtin], (8 lsl 20) + 118
    | Forest -> "forest", ["output"; "range_check"; builtin], 65536
    | Signed_declaration ->
        "signed-declaration", ["output"; "range_check"; "bitwise"; "keccak"; builtin; "sha3_384_bytes"],
        compact_limit in
  if program.builtins <> required_builtins then
    failwith "unexpected fixed-suite state program builtins";
  let layout = match format with
    | Signed_declaration -> if algorithm = 2 then "perseverance_blake2s_envelope" else "perseverance_blake3_envelope"
    | Sequential | Forest -> "perseverance_" ^ builtin in
  {format;format_name;public_size=public_size format;witness_limit;layout;digest;program}

let execute ?image v input expected budget =
  let {format;format_name;public_size;witness_limit;layout;digest;program} = v in
  if String.length input > witness_limit then failwith "input too large";
  if format = Signed_declaration && String.length input < 461 then failwith "compact declaration header too short";
  let consumed = ref false in
  let register, compile_hint = Hints.extend () in
  register Pq_input.hint (fun ctx vm ->
    if !consumed then failwith "state input hint executed twice";
    consumed := true;
    Pq_input.assign vm ctx input);
  let runner = Runner.initialize ?image ~compile_hint {Cairo_run.default_config with layout} program in
  Cpu.run ~stop:(runner.end_seg, 0) ~steps:budget runner.vm runner.hints;
  if runner.vm.pc_seg <> runner.end_seg || runner.vm.pc <> 0 then failwith "state step limit exhausted";
  if not !consumed then failwith "state verifier did not read its input";
  Finalize.end_run runner ~secure:true ~allow_missing:false;
  let pos = ref 0 in
  Artifacts.iter_output_lines runner (fun word ->
    if !pos >= public_size || word <> string_of_int (Char.code expected.[!pos]) then
      failwith "state statement mismatch";
    incr pos);
  if !pos <> public_size then failwith "incomplete state statement";
  let receipt = if format = Signed_declaration then
      ["statement_sha256", `String (hex (Sha256.digest expected)); "public_hex", `String (hex expected)]
    else [] in
  `Assoc (["witness_format", `String format_name; "layout", `String layout; "program_sha256", `String digest;
           "steps", `Int runner.vm.steps; "public_bytes", `Int !pos] @ receipt)

let check ~algorithm ~builtin format program_file pin input_file statement_file budget =
  let expected = read_bounded statement_file (public_size format) in
  validate_public algorithm format expected;
  if budget <= 0 then failwith "step limit must be positive";
  let v = prepare ~algorithm ~builtin format program_file pin in
  let input = read_bounded input_file v.witness_limit in
  print_endline (Yojson.Safe.to_string (execute v input expected budget))

let session ~algorithm ~builtin program pin steps count =
  if count < 1 || count > 64 then failwith "request count outside 1..64";
  if steps < 1 || steps > 50000000 then failwith "session step limit outside 1..50000000";
  (* Bound waiting for partial input, blocked output, and the complete session. *)
  Sys.set_signal Sys.sigalrm Sys.Signal_default;
  ignore (Unix.alarm 300);
  let v = prepare ~algorithm ~builtin Signed_declaration program pin in
  let image = Program_image.prepare v.program in
  let verify input expected =
    validate_public algorithm Signed_declaration expected;
    Felt.with_temporary_slots (fun () -> execute ~image v input expected steps) in
  Pq_session.serve ~pin:v.digest ~layout:v.layout ~steps ~count ~max_tape:compact_limit verify


let main ~algorithm ~builtin =
  let run format program pin input expected steps =
    try check ~algorithm ~builtin format program pin input expected (int_of_string steps)
    with exn -> prerr_endline (Printexc.to_string exn); exit 1 in
  match Array.to_list Sys.argv with
  | [_; "--signed-declaration-session"; program; pin; steps; count] ->
      (try session ~algorithm ~builtin program pin (int_of_string steps) (int_of_string count)
       with exn -> prerr_endline (Printexc.to_string exn); exit 1)
  | [_; program; pin; input; expected; steps] -> run Sequential program pin input expected steps
  | [_; "--forest"; program; pin; input; expected; steps] -> run Forest program pin input expected steps
  | [_; "--signed-declaration"; program; pin; input; expected; steps] -> run Signed_declaration program pin input expected steps
  | _ ->
      prerr_endline "usage: FIXED_SUITE_CHECKER [--forest|--signed-declaration] PROGRAM TRUSTED_SHA256 INPUT EXPECTED_PUBLIC_BYTES MAX_STEPS (110 state, 346 signed declaration)";
      prerr_endline "       FIXED_SUITE_CHECKER --signed-declaration-session PROGRAM TRUSTED_SHA256 MAX_STEPS REQUEST_COUNT";
      exit 2

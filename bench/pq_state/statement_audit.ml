(* Execute a locally selected audit program on a single bounded PSTC byte input.
   The caller supplies the full expected public statement independently. *)
open Cairovm

let read_bounded path maximum = In_channel.with_open_bin path (fun ic ->
  let size = in_channel_length ic in
  if size > maximum then invalid_arg "file exceeds input bound";
  really_input_string ic size)

let input_hint =
  "ids.input_size = len(program_input[\"profiled_state_v1\"])\n" ^
  "ids.input = segments.gen_arg(program_input[\"profiled_state_v1\"])"

let verify_instances run export =
  match List.find_opt (fun b -> b.Builtin.kind = Blake3) run.Runner.vm.builtins with
  | None -> 0
  | Some b ->
      let count = b.stop_ptr / 44 in
      let check channel =
        for i = 0 to count - 1 do
          let offset = i * 44 in
          let inputs = Array.init 28 (fun j -> Felt.to_nat (Vm.read run.vm b.base (offset + j))) in
          let expected = Pq_blake3.compress_portable (Array.sub inputs 0 8) (Array.sub inputs 8 16)
            ~counter_lo:inputs.(24) ~counter_hi:inputs.(25) ~block_len:inputs.(26) ~flags:inputs.(27) in
          Array.iteri (fun j word ->
            let cell = Deduce.deduce_builtin run.vm b b.base (offset + 28 + j) in
            if cell <> Felt.of_int word then failwith "portable BLAKE3 output mismatch") expected;
          Option.iter (fun oc ->
            let wire = Bytes.create (44 * 4) in
            let put j v = Bytes.set_int32_le wire (4 * j) (Int32.of_int v) in
            Array.iteri put inputs;
            Array.iteri (fun j -> put (28 + j)) expected;
            output_bytes oc wire) channel
        done in
      (match export with None -> check None | Some path -> Out_channel.with_open_bin path (fun oc -> check (Some oc)));
      count

let execute (program : Program.t) ~data ~expected ~steps ~collect ~profile ~export ~output_limit ~output_path =
  let reg, compile_hint = Hints.extend () in
  let loaded = ref false in
  reg input_hint (fun ctx vm ->
    if !loaded then Errors.fail "PSTC input hint executed twice";
    loaded := true;
    let seg = Vm.add_segment vm in
    String.iteri (fun i c -> Vm.write vm seg i (Felt.of_int (Char.code c))) data;
    Hintrt.set_val vm ctx "input" (Felt.reloc seg 0);
    Hintrt.set_val vm ctx "input_size" (Felt.of_int (String.length data)));
  let layout = if List.mem "blake3" program.builtins then "perseverance_blake3" else "all_cairo" in
  let config = { Cairo_run.default_config with layout; trace = collect || Option.is_some profile } in
  let r = Runner.initialize ~compile_hint config program in
  let start = Unix.gettimeofday () in
  Cpu.run ~stop:(r.end_seg, 0) ~steps r.vm r.hints;
  if r.vm.pc_seg <> r.end_seg || r.vm.pc <> 0 then failwith "PSTC step limit exhausted";
  if not !loaded then failwith "PSTC input was not consumed";
  Finalize.end_run r ~secure:true ~allow_missing:false;
  let elapsed = Unix.gettimeofday () -. start in

  let instances = verify_instances r export in
  let output = if collect then begin
    let segment = List.find (fun b -> b.Builtin.kind = Output) r.vm.builtins in
    if segment.stop_ptr > output_limit then failwith "public output exceeds bound";
    String.init segment.stop_ptr (fun i ->
      let value = Vm.read r.vm segment.base i in
      if value = Felt.empty || not (Felt.is_felt value) then failwith "guest output is not a felt";
      Char.chr (Felt.to_nat value))
  end else begin
    Artifacts.output_lines r |> List.map (fun s -> Char.chr (int_of_string s)) |> List.to_seq |> String.of_seq
  end in
  Option.iter (fun bytes -> if bytes <> output then failwith "public statement mismatch") expected;
  Option.iter (fun path ->
    let counts = Array.make (Array.length program.data) 0 in
    let cursor = ref 0 in
    for _ = 1 to r.vm.steps do
      let next, seg, pc, _, _ = Resources.trace_entry r.vm.trace !cursor in
      if seg <> 0 then failwith "profile includes non-program code";
      counts.(pc) <- counts.(pc) + 1;
      cursor := next
    done;
    Out_channel.with_open_text path (fun oc ->
      Array.iteri (fun pc n -> if n <> 0 then Printf.fprintf oc "%d %d\n" pc n) counts)) profile;
  if collect then begin
    let holes = Resources.memory_holes r in
    Out_channel.with_open_bin output_path (fun oc -> output_string oc output);
    Printf.printf "n_memory_holes=%d" holes;
    List.iter (fun b ->
      Printf.printf " %s_builtin=%d" (Builtin.bname b.Builtin.kind) (Resources.used_instances r b))
      r.vm.builtins;
    print_newline ()
  end;
  Printf.printf "layout=%s steps=%d elapsed_s=%.6f public_bytes=%d blake3_instances=%d\n"
    layout r.vm.steps elapsed (String.length output) instances

let single () =
  (* Authenticated image transcripts publish the complete checked word table.
     The historical state-audit invocation retains its 1 KiB public limit. *)
  let collect = Array.length Sys.argv > 1 && Sys.argv.(1) = "--collect-guest" in
  let first = if collect || (Array.length Sys.argv > 1 && Sys.argv.(1) = "--image-transcript") then 2 else 1 in
  let arg i = Sys.argv.(first + i) in
  let count = Array.length Sys.argv - first in
  let output_limit = if collect then begin
    if count <> 5 then invalid_arg "--collect-guest PROGRAM INPUT OUTPUT MAX_STEPS MAX_OUTPUT";
    let n = int_of_string (arg 4) in
    if n < 0 || n > 128 * 1024 then invalid_arg "guest output bound";
    n
  end else if first = 2 then 128 * 1024 else 1024 in
  let profile = if collect then None else match count with
    | 4 -> None
    | 5 | 6 -> Some (arg 4)
    | _ -> failwith "usage: audit [--image-transcript] PROGRAM INPUT EXPECTED MAX_STEPS [PC_COUNTS [BLAKE3_WORDS]]" in
  let program = Program.load_file (arg 0) in
  let data = read_bounded (arg 1) (if collect then 128 * 1024 else 8 * 1024 * 1024 + 1024) in
  let expected = if collect then None else Some (read_bounded (arg 2) output_limit) in
  let steps = int_of_string (arg 3) in
  if steps <= 0 then invalid_arg "step limit must be positive";
  let export = if count = 6 then Some (arg 5) else None in
  execute program ~data ~expected ~steps ~collect ~profile ~export ~output_limit ~output_path:(arg 2)

(* The host owns the private working directory and serializes requests. Only
   immutable program data survives between executions. End a faulty worker
   so a partial receipt can never be consumed by the next caller. *)
let serve ~collect program_path =
  let program = Program.load_file program_path in
  let rec loop () =
    match input_line stdin with
    | exception End_of_file -> ()
    | line ->
        (match String.split_on_char ' ' line with
        | [limit; bound] ->
            let steps = int_of_string limit and output_limit = int_of_string bound in
            let maximum = if collect then 128 * 1024 else 1024 in
            if steps <= 0 || output_limit < 0 || output_limit > maximum then
              invalid_arg "audit request bounds";
            let data = read_bounded "input" (if collect then 128 * 1024 else 8 * 1024 * 1024 + 1024) in
            let expected = if collect then None else Some (read_bounded "public" output_limit) in
            execute program ~data ~expected ~steps ~collect ~profile:None
              ~export:None ~output_limit ~output_path:"output";
            flush stdout
        | _ -> invalid_arg "guest request");
        loop ()
  in loop ()

let () =
  match Array.to_list Sys.argv with
  | [_; "--serve-guest"; program] -> serve ~collect:true program
  | [_; "--serve-statement"; program] -> serve ~collect:false program
  | _ -> single ()

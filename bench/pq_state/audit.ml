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

let () =
  (* Authenticated image transcripts publish the complete checked word table.
     The historical state-audit invocation retains its 1 KiB public limit. *)
  let first = if Array.length Sys.argv > 1 && Sys.argv.(1) = "--image-transcript" then 2 else 1 in
  let arg i = Sys.argv.(first + i) in
  let count = Array.length Sys.argv - first in
  let profile = match count with
    | 4 -> None
    | 5 | 6 -> Some (arg 4)
    | _ -> failwith "usage: audit [--image-transcript] PROGRAM INPUT EXPECTED MAX_STEPS [PC_COUNTS [BLAKE3_WORDS]]" in
  let program = Program.load_file (arg 0) in
  let data = read_bounded (arg 1) (8 * 1024 * 1024 + 1024) in
  let expected = read_bounded (arg 2) (if first = 2 then 128 * 1024 else 1024) in
  let steps = int_of_string (arg 3) in
  if steps <= 0 then invalid_arg "step limit must be positive";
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
  let config = { Cairo_run.default_config with layout; trace = Option.is_some profile } in
  let r = Runner.initialize ~compile_hint config program in
  let start = Unix.gettimeofday () in
  Cpu.run ~stop:(r.end_seg, 0) ~steps r.vm r.hints;
  if r.vm.pc_seg <> r.end_seg || r.vm.pc <> 0 then failwith "PSTC step limit exhausted";
  if not !loaded then failwith "PSTC input was not consumed";
  Finalize.end_run r ~secure:true ~allow_missing:false;
  let elapsed = Unix.gettimeofday () -. start in
  let export = if count = 6 then Some (arg 5) else None in
  let instances = verify_instances r export in
  let output = Artifacts.output_lines r |> List.map (fun s -> Char.chr (int_of_string s)) in
  if String.of_seq (List.to_seq output) <> expected then failwith "public statement mismatch";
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
  Printf.printf "layout=%s steps=%d elapsed_s=%.6f public_bytes=%d blake3_instances=%d\n"
    layout r.vm.steps elapsed (String.length expected) instances

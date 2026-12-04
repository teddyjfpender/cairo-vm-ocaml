(* Execute a locally selected audit program on a single bounded PSTC byte input.
   The caller supplies the full expected public statement independently. *)
open Cairovm

let read_bounded path maximum = In_channel.with_open_bin path (fun ic ->
  let size = in_channel_length ic in
  if size > maximum then invalid_arg "file exceeds input bound";
  really_input_string ic size)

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

let span_stats ?(sha3=false) run export =
  let vm = run.Runner.vm in
  let count = ref 0 and bytes = ref 0 in
  let visit channel = List.iter (fun (b : Builtin.builtin) ->
    let selected = if sha3 then b.kind = Sha3_384_bytes else b.kind = Blake3_bytes || b.kind = Blake2s_bytes in
    let width = if sha3 then 52 else 36 in
    if selected then
      for instance = 0 to b.stop_ptr / width - 1 do
        let start = instance * width in
        incr count;
        for i = 0 to 1 do
          let ptr = Vm.read vm b.base (start + 2*i) in
          let n = Felt.to_nat (Vm.read vm b.base (start + 2*i + 1)) in
          bytes := !bytes + n;
          Option.iter (fun oc ->
            output_binary_int oc n;
            for j = 0 to n - 1 do
              output_byte oc (Felt.to_nat (Vm.read vm (Felt.rseg ptr) (Felt.roff ptr + j)))
            done) channel
        done;
        Option.iter (fun oc ->
          for j = 0 to width - 5 do
            output_byte oc (Felt.to_nat (Deduce.deduce_builtin vm b b.base (start + 4 + j)))
          done) channel
      done) vm.builtins in
  (match export with None -> visit None | Some path -> Out_channel.with_open_bin path (fun oc -> visit (Some oc)));
  !count, !bytes

let () =
  let profile = match Array.length Sys.argv with
    | 5 -> None
    | 6 | 7 | 8 | 9 -> Some Sys.argv.(5)
    | _ -> failwith "usage: audit PROGRAM INPUT EXPECTED MAX_STEPS [PC_COUNTS [BLAKE3_WORDS [SPAN_RECORDS [BYTE_OPS_RECORDS]]]]" in
  let program = Program.load_file Sys.argv.(1) in
  (* The largest v3 join concatenates an 8 MiB signed payload, 4 MiB
     of ordered writes, and two independent 32-bit lengths. *)
  let data = read_bounded Sys.argv.(2) (12 * 1024 * 1024 + 8) in
  let expected = read_bounded Sys.argv.(3) 1024 in
  let steps = int_of_string Sys.argv.(4) in
  if steps <= 0 then invalid_arg "step limit must be positive";
  let reg, compile_hint = Hints.extend () in
  let artifacts = Sys.getenv_opt "OXCAIRO_AUDIT_ARTIFACTS" in
  let resources_path = Sys.getenv_opt "OXCAIRO_AUDIT_RESOURCES" in
  let scalar_input = Sys.getenv_opt "OXCAIRO_AUDIT_SCALAR_INPUT" = Some "1" in
  let input_segment = ref (-1) in
  reg Pq_input.hint (fun ctx vm ->
    if !input_segment >= 0 then Errors.fail "PSTC input hint executed twice";
    let seg = if scalar_input then begin
      let seg = Vm.add_segment vm in
      String.iteri (fun i c -> Vm.write vm seg i (Felt.of_int (Char.code c))) data;
      seg
    end else Vm.add_byte_segment vm data in
    input_segment := seg;
    Pq_input.bind vm ctx seg (String.length data));
  let layout =
    if List.mem "sha3_384_bytes" program.builtins then
      (if List.mem "blake3_bytes" program.builtins then "perseverance_blake3_envelope" else "perseverance_blake2s_envelope")
    else if List.mem "pq_path_ops" program.builtins then
      (if List.mem "blake3_bytes" program.builtins then "perseverance_blake3_path" else "perseverance_blake2s_path")
    else if List.mem "pq_byte_ops" program.builtins then
      (if List.mem "blake3_bytes" program.builtins then "perseverance_blake3_byte_ops" else "perseverance_blake2s_byte_ops")
    else if List.mem "blake3_bytes" program.builtins then "perseverance_blake3_bytes"
    else if List.mem "blake2s_bytes" program.builtins then "perseverance_blake2s_bytes"
    else if List.mem "blake3" program.builtins then "perseverance_blake3"
    else "all_cairo" in
  let config = { Cairo_run.default_config with layout; trace = Option.is_some profile || Option.is_some artifacts || Option.is_some resources_path } in
  let r = Runner.initialize ~compile_hint config program in
  r.vm.allow_pq_blake2s_batch <- Sys.getenv_opt "OXC_PQ_AUDIT_SCALAR" <> Some "1";
  let start = Unix.gettimeofday () in
  Cpu.run ~stop:(r.end_seg, 0) ~steps r.vm r.hints;
  if r.vm.pc_seg <> r.end_seg || r.vm.pc <> 0 then failwith "PSTC step limit exhausted";
  if !input_segment < 0 then failwith "PSTC input was not consumed";
  Finalize.end_run r ~secure:true ~allow_missing:false;
  let elapsed = Unix.gettimeofday () -. start in
  Option.iter (fun dir ->
    Artifacts.write_trace r (Filename.concat dir "trace");
    Artifacts.write_memory r (Filename.concat dir "memory");
    ignore (Resources.range_accessed r (Felt.reloc 0 0) 1);
    Out_channel.with_open_bin (Filename.concat dir "resources") (fun oc ->
      Marshal.to_channel oc (r.vm.steps, Resources.memory_holes r, r.acc.bits, r.acc.count,
        r.acc.rc_lo, r.acc.rc_hi, r.vm.hi, r.vm.pq_byte_work, r.vm.watched) [])) artifacts;
  let export = if Array.length Sys.argv >= 7 then Some Sys.argv.(6) else None in
  let instances = verify_instances r export in
  let span_export = if Array.length Sys.argv >= 8 then Some Sys.argv.(7) else None in
  let spans, input_bytes = span_stats r span_export in
  Option.iter (fun path -> ignore (span_stats ~sha3:true r (Some path)))
    (Sys.getenv_opt "OXCAIRO_AUDIT_SHA3_SPANS");
  if Array.length Sys.argv = 9 then Byte_ops_wire.write r !input_segment Sys.argv.(8);
  let output = Artifacts.output_lines r |> List.map (fun s -> Char.chr (int_of_string s)) in
  if String.of_seq (List.to_seq output) <> expected then failwith "public statement mismatch";
  Option.iter (fun path ->
    let counters = List.filter_map (fun b ->
      let count = Resources.used_instances r b in
      if count = 0 then None else Some (Builtin.bname b.Builtin.kind ^ "_builtin", `Int count)) r.vm.builtins in
    Yojson.Safe.to_file path (`Assoc [
      "n_steps", `Int r.vm.steps;
      "n_memory_holes", `Int (Resources.memory_holes r);
      "builtin_instance_counter", `Assoc counters])) resources_path;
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
  Printf.printf "layout=%s steps=%d elapsed_s=%.6f public_bytes=%d blake3_instances=%d span_instances=%d span_input_bytes=%d blake2s_batches=%d\n"
    layout r.vm.steps elapsed (String.length expected) instances spans input_bytes r.vm.pq_blake2s_batches

open Cairovm

(* Inject a non-byte or an unassigned cell in the ordinary input hint.
   This test gate succeeds only on VM rejection before comparing output. *)
let () =
  let program = Program.load_file Sys.argv.(1) in
  let bytes = In_channel.with_open_bin Sys.argv.(2) In_channel.input_all in
  let offset = int_of_string Sys.argv.(3) in
  if offset < 0 || offset >= String.length bytes then invalid_arg "fault offset";
  let mutation = Sys.argv.(4) in
  let layout = if List.mem "pq_byte_ops" program.builtins then
      (if List.mem "blake3_bytes" program.builtins then "perseverance_blake3_byte_ops" else "perseverance_blake2s_byte_ops")
    else if List.mem "blake3_bytes" program.builtins then "perseverance_blake3_bytes"
    else "perseverance_blake2s_bytes" in
  let reg, compile_hint = Hints.extend () in
  reg "ids.input_size = len(program_input[\"profiled_state_v1\"])\nids.input = segments.gen_arg(program_input[\"profiled_state_v1\"])"
    (fun ctx vm ->
      let seg = Vm.add_segment vm in
      String.iteri (fun i byte ->
        if i <> offset then Vm.write vm seg i (Felt.of_int (Char.code byte))
        else match mutation with
          | "missing" -> ()
          | "pointer" -> Vm.write vm seg i (Felt.reloc seg 0)
          | "256" -> Vm.write vm seg i (Felt.of_int 256)
          | _ -> invalid_arg "unknown fault") bytes;
      Hintrt.set_val vm ctx "input" (Felt.reloc seg 0);
      Hintrt.set_val vm ctx "input_size" (Felt.of_int (String.length bytes)));
  let runner = Runner.initialize ~compile_hint {Cairo_run.default_config with layout} program in
  try
    Cpu.run ~stop:(runner.end_seg, 0) ~steps:100_000_000 runner.vm runner.hints;
    if runner.vm.pc_seg <> runner.end_seg then failwith "step limit";
    Finalize.end_run runner ~secure:true ~allow_missing:false;
    failwith "malformed input was accepted"
  with Errors.Vm_error message -> Printf.printf "rejected offset=%d mutation=%s: %s\n" offset mutation message

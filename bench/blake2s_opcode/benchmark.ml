open Cairovm

(* All cells use VM writes and the actual run loop. Program words have separate
   PCs so a cached batch can progress normally, as in a compression stream. *)
let micro n =
  if n < 1 || n > 1_000_000 then invalid_arg "micro count must be 1..1000000";
  let vm = Vm.create ~trace:false in
  for _ = 0 to 3 do ignore (Vm.add_segment vm) done;
  (* The frame supplies the counter, state and 128 different messages. AP
     advances over a distinct output pointer for each instruction. *)
  vm.fp <- n;
  Vm.write vm 1 n (Felt.of_int 64);
  Vm.write vm 1 (n + 1) (Felt.reloc 2 0);
  let words = Array.init 128 (fun j ->
    Vm.write vm 1 (n + 2 + j) (Felt.reloc 2 (8 + 16 * j));
    let base = Int64.logor 0x080b000080018000L (Int64.shift_left (Int64.of_int (0x8002 + j)) 32) in
    Felt.of_z (Z.logor (Z.shift_left (Z.of_int (1 + j mod 2)) 63) (Z.of_int64 base))) in
  for i = 0 to 8 + 16 * 128 - 1 do Vm.write vm 2 i (Felt.of_int (i * 7919)) done;
  for i = 0 to n - 1 do
    Vm.write vm 0 i words.(i mod 128);
    Vm.write vm 1 i (Felt.reloc 3 (8 * i))
  done;
  Vm.grow_seg vm 3 (8 * n);
  Opcode_ext.install ();
  let run () =
    vm.pc <- 0;
    vm.ap <- 0;
    let start = Unix.gettimeofday () in
    Cpu.run ~stop:(0,n) ~steps:(n+8192) vm [||];
    if vm.pc <> n || vm.ap <> n then failwith "incomplete compression stream";
    Unix.gettimeofday () -. start in
  ignore (run ());
  let elapsed = run () in
  Printf.printf "steps=%d time=%.9f digest0=%s\n" n elapsed (Felt.to_string (Vm.read vm 3 0))

let audit program_path input expected trace_dir =
  let read path = In_channel.with_open_bin path In_channel.input_all in
  let program = Program.load_file program_path and bytes = read input in
  let reg, compile_hint = Hints.extend () in
  reg "ids.input_size = len(program_input[\"profiled_state_v1\"])\nids.input = segments.gen_arg(program_input[\"profiled_state_v1\"])"
    (fun ctx vm ->
      let seg = Vm.add_segment vm in
      String.iteri (fun i byte -> Vm.write vm seg i (Felt.of_int (Char.code byte))) bytes;
      Hintrt.set_val vm ctx "input" (Felt.reloc seg 0);
      Hintrt.set_val vm ctx "input_size" (Felt.of_int (String.length bytes)));
  let trace = trace_dir <> "-" in
  let runner = Runner.initialize ~compile_hint {Cairo_run.default_config with layout="all_cairo";trace} program in
  let start = Unix.gettimeofday () in
  Cpu.run ~stop:(runner.end_seg, 0) ~steps:100_000_000 runner.vm runner.hints;
  if runner.vm.pc_seg <> runner.end_seg then failwith "audit step limit";
  Finalize.end_run runner ~secure:true ~allow_missing:false;
  let elapsed = Unix.gettimeofday () -. start in
  let out = Artifacts.output_lines runner |> List.map (fun v -> Char.chr (int_of_string v)) |> List.to_seq |> String.of_seq in
  if out <> read expected then failwith "public statement mismatch";
  if trace then begin
    Artifacts.write_trace runner (Filename.concat trace_dir "trace");
    Artifacts.write_memory runner (Filename.concat trace_dir "memory");
    ignore (Resources.range_accessed runner (Felt.reloc 0 0) 1);
    Out_channel.with_open_bin (Filename.concat trace_dir "resources") (fun ch ->
      Marshal.to_channel ch (runner.vm.steps, Resources.memory_holes runner, runner.acc.bits, runner.acc.count,
        runner.acc.rc_lo, runner.acc.rc_hi, Array.sub runner.vm.hi 0 runner.vm.nsegs, out) [])
  end;
  Printf.printf "steps=%d time=%.9f public_bytes=%d\n" runner.vm.steps elapsed (String.length out)

let () = match Array.to_list Sys.argv with
  | [_;"micro";n] -> micro (int_of_string n)
  | [_;"audit";program;input;expected;dir] -> audit program input expected dir
  | _ -> failwith "usage: benchmark micro N | audit PROGRAM INPUT EXPECTED TRACE_DIR_OR_DASH"

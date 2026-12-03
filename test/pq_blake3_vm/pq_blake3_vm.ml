open Cairovm

let rejected msg f =
  match f () with
  | exception Errors.Vm_error detail ->
      if not (try ignore (Str.search_forward (Str.regexp_string msg) detail 0); true
              with Not_found -> false) then failwith detail
  | _ -> failwith ("expected rejection: " ^ msg)

let config = { Cairo_run.default_config with layout = "perseverance_blake3"; trace = true }
let program = Program.load_file "empty.json"
let instance runner =
  List.find (fun b -> b.Builtin.kind = Blake3) runner.Runner.vm.builtins

let () =
  let run = Cairo_run.run ~config program in
  (* First 64 XOF bytes of the official empty input vector, little-endian words. *)
  let bytes = Buffer.create 64 in
  List.iter (fun word ->
    Buffer.add_int32_le bytes (Int64.to_int32 (Int64.of_string word))) (Artifacts.output_lines run);
  let hex = String.concat "" (List.init 64 (fun i -> Printf.sprintf "%02x" (Char.code (Buffer.nth bytes i)))) in
  assert (hex = "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262e00f03e7b69af26b7faaf09fcd333050338ddfe085b8cc869ca98b206c08243a");
  assert ((instance run).stop_ptr = 44);
  List.iter (fun layout ->
    rejected "requires the secure perseverance_blake3" (fun () ->
      Runner.initialize {config with layout; allow_missing_builtins=true} program))
    ["starknet"; "all_cairo"; "plain"];
  rejected "requires the secure" (fun () -> Runner.initialize {config with secure_run=false} program);
  rejected "no Cairo proof layout" (fun () -> Runner.initialize ~proof:true config program);
  rejected "no Cairo PIE encoding" (fun () ->
    Pie.write run ~main:0 ~secure:true ~merge_extra_segments:false "invalid.zip");
  let bad index value message =
    let r = Runner.initialize config program in
    let b = instance r in
    for i = 0 to 27 do Vm.write r.vm b.base i (if i = index then value else Felt.zero) done;
    rejected message (fun () -> Deduce.deduce_builtin r.vm b b.base 28)
  in
  bad 0 (Felt.of_int 0x100000000) "exceeds u32";
  bad 8 (Felt.of_int (-1)) "exceeds u32";
  bad 24 (Felt.reloc 1 0) "expected integer";
  bad 26 (Felt.of_int 65) "block length";
  bad 27 (Felt.of_int 128) "undefined flags";
  let r = Runner.initialize config program in
  let b = instance r in
  assert (Deduce.deduce_builtin r.vm b b.base 28 = Felt.empty);
  for i = 0 to 27 do Vm.write r.vm b.base i Felt.zero done;
  Vm.write r.vm b.base 43 (Felt.of_int (-1));
  rejected "Inconsistent auto-deduction" (fun () -> Resources.verify_auto_deductions r.vm)

let serialized write run =
  let path = Filename.temp_file "blake3-vm-" ".bin" in
  Fun.protect ~finally:(fun () -> Sys.remove path) (fun () ->
    write run path;
    In_channel.with_open_bin path In_channel.input_all)

let () =
  let fast = Cairo_run.run ~config program in
  let scalar = Runner.initialize config program in
  while scalar.vm.pc_seg <> scalar.end_seg || scalar.vm.pc <> 0 do
    assert (scalar.vm.steps < fast.vm.steps);
    Runner.run_for_steps scalar 1
  done;
  Finalize.end_run scalar ~secure:true ~allow_missing:false;
  assert (fast.vm.steps = scalar.vm.steps);
  assert (serialized Artifacts.write_trace fast = serialized Artifacts.write_trace scalar);
  assert (serialized Artifacts.write_memory fast = serialized Artifacts.write_memory scalar)

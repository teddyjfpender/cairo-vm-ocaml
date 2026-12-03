open Cairovm

let hex s =
  String.concat "" (List.init (String.length s) (fun i -> Printf.sprintf "%02x" (Char.code s.[i])))

let reject fragment f =
  match f () with
  | exception Errors.Vm_error detail -> ignore (Str.search_forward (Str.regexp_string fragment) detail 0)
  | _ -> failwith ("expected rejection: " ^ fragment)

let run layout =
  let config = {Cairo_run.default_config with layout} in
  let template = Program.load_file "../pq_blake3_vm/empty.json" in
  let program = {template with builtins=["sha3_384_bytes"]} in
  let runner = Runner.initialize config program in
  let vm = runner.vm and b = List.hd runner.vm.builtins in
  let record i left n right m =
    List.iteri (fun j v -> Vm.write vm b.base (52*i+j) v) [left; Felt.of_int n; right; Felt.of_int m] in
  let at i j = Deduce.deduce_cell vm b.base (52*i+4+j) in
  let transcript = Buffer.create (48*520) in
  for n = 0 to 519 do
    let byte i = Char.chr ((73*i + 13*n) land 255) in
    let cut = if n=0 then 0 else (37*n+17) mod (n+1) in
    let left = Vm.add_byte_segment vm ("x" ^ String.init cut byte) in
    let right = Vm.add_byte_segment vm (String.init (n-cut) (fun j -> byte (cut+j)) ^ "y") in
    record n (Felt.reloc left 1) cut (Felt.reloc right 0) (n-cut);
    for j=0 to 47 do Buffer.add_char transcript (Char.chr (Felt.to_nat (at n j))) done
  done;
  assert (hex (Sha256.digest (Buffer.contents transcript)) = "71cc2823722015870271f3500ecb8cf3b6f9dc735c637e6797bee81b09a07529");
  let source = Vm.add_segment vm in
  for j=0 to 106 do if j <> 103 then Vm.write vm source j Felt.zero done;
  let p = Felt.reloc source 0 in
  record 520 p 104 p 0;
  reject "assigned u8" (fun () -> at 520 47);
  record 521 p 1 (Felt.reloc b.base 0) 1;
  reject "ordinary non-temporary" (fun () -> at 521 0);
  record 522 p 0 p 107;
  reject "assigned u8" (fun () -> at 522 0);
  record 523 p 1 p 108;
  reject "extent" (fun () -> at 523 0);
  reject "instance limit" (fun () -> at Pq_byte_span.max_instances 0);
  record 524 p 1 p 0;
  vm.pq_byte_work <- Pq_byte_span.max_work;
  reject "budget" (fun () -> at 524 0);
  let fresh = Runner.initialize config program in
  let desc = List.hd fresh.vm.builtins in
  let seg = Vm.add_byte_segment fresh.vm "" in
  List.iteri (fun i v -> Vm.write fresh.vm desc.base i v)
    [Felt.reloc seg 0; Felt.zero; Felt.reloc seg 0; Felt.zero];
  Vm.write fresh.vm desc.base 51 (Felt.of_int 256);
  reject "Inconsistent" (fun () -> Resources.verify_auto_deductions fresh.vm);
  List.iter (fun wrong -> reject "secure" (fun () ->
    Runner.initialize {config with layout=wrong; allow_missing_builtins=true} program))
    ["starknet";"all_cairo";"perseverance_blake2s_byte_ops";"perseverance_blake3_bytes"];
  reject "secure" (fun () -> Runner.initialize {config with secure_run=false} program);
  reject "no Cairo proof" (fun () -> Runner.initialize ~proof:true config program);
  reject "PIE" (fun () -> Pie.write fresh ~main:0 ~secure:true ~merge_extra_segments:false "bad.zip")

let () =
  run "perseverance_blake2s_envelope";
  run "perseverance_blake3_envelope"

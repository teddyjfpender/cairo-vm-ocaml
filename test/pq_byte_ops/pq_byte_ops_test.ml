open Cairovm

let reject needle f =
  match f () with
  | exception Errors.Vm_error text ->
      if not (try ignore (Str.search_forward (Str.regexp_string needle) text 0); true
              with Not_found -> false) then failwith text
  | _ -> failwith ("expected rejection: " ^ needle)

let program = Program.load_file "../pq_blake3_vm/empty.json"
let run kind layout =
  let cfg = {Cairo_run.default_config with layout} in
  let prog = {program with builtins=[Builtin.bname kind;"pq_byte_ops"]} in
  let fresh () =
    let r = Runner.initialize cfg prog in
    r, List.find (fun (b : Builtin.builtin) -> b.kind = Byte_ops) r.vm.builtins in
  let runner,b = fresh () in
  let vm = runner.vm in
  let seg bytes =
    let s = Vm.add_segment vm in
    Bytes.iteri (fun i c -> Vm.write vm s i (Felt.of_int (Char.code c))) bytes;
    s in
  let data = Bytes.init 116 (fun i -> Char.chr ((i * 239 + 191) mod 256)) in
  let s = seg data and t = seg data in
  let record i mode a bptr n =
    List.iteri (fun j v -> Vm.write vm b.base (9*i+j) v) [Felt.of_int mode; a; bptr; Felt.of_int n] in
  let ptr s i = Felt.reloc s i in
  let at i j = Deduce.deduce_cell vm b.base (9*i+4+j) in
  Vm.watch_segment vm s 116;
  for i=0 to 12 do
    record i 0 (ptr s i) Felt.zero 104;
    for j=0 to 4 do
      let expected = ref Z.zero in
      for k=0 to (if j=4 then 3 else 24) do
        let byte = Char.code (Bytes.get data (i+25*j+k)) in
        expected := Z.add !expected (Z.shift_left (Z.of_int byte) (8*k))
      done;
      assert (Felt.to_z (at i j) = !expected)
    done
  done;
  assert (Vm.watched_range vm (ptr s 0) 116);
  record 13 1 (ptr s 4) (ptr t 4) 108;
  for i=0 to 4 do assert (at 13 i = Felt.of_int (if i=0 then 1 else 0)) done;
  let charged = vm.pq_byte_work in
  assert (charged = 13*104 + 216);
  assert (at 13 0 = Felt.of_int 1 && vm.pq_byte_work = charged);
  record 14 1 (ptr s 116) (ptr t 116) 0;
  assert (at 14 0 = Felt.of_int 1);
  record 15 1 (ptr s 1) (ptr t 0) 103;
  reject "source bytes differ" (fun () -> at 15 0);
  record 16 0 (ptr s 0) (ptr t 0) 104;
  reject "Invalid Keccak" (fun () -> at 16 0);
  (* A malformed late byte must not publish an earlier packed field element. *)
  for i = 0 to 103 do
    let damaged = Vm.add_segment vm in
    for j = 0 to 103 do
      if i <> j then Vm.write vm damaged j (Felt.of_int 255)
      else if i mod 3 = 1 then Vm.write vm damaged j (Felt.of_int 256)
      else if i mod 3 = 2 then Vm.write vm damaged j (ptr s 0)
    done;
    record (30 + i) 0 (ptr damaged 0) Felt.zero 104;
    let slots = !Felt.pool_n in
    reject (Printf.sprintf "assigned u8 at %d:%d" damaged i) (fun () -> at (30 + i) 0);
    assert (!Felt.pool_n = slots)
  done;
  let zeros = seg (Bytes.make 104 '\000') in
  record 135 0 (ptr zeros 0) Felt.zero 104;
  let slots = !Felt.pool_n in
  for j = 0 to 4 do assert (at 135 j = Felt.zero) done;
  assert (!Felt.pool_n = slots);
  (* Near the pool limit, five small words still require no field slots. *)
  record 136 0 (ptr zeros 0) Felt.zero 104;
  let capacity = Bigarray.Array1.dim Felt.pool / 32 in
  Fun.protect ~finally:(fun () -> Felt.pool_n := slots) (fun () ->
    Felt.pool_n := capacity;
    for j = 0 to 4 do assert (at 136 j = Felt.zero) done;
    assert (!Felt.pool_n = capacity));
  record 17 0 (ptr s 0) Felt.zero 103;
  reject "Invalid Keccak" (fun () -> at 17 0);
  record 18 0 (ptr s 13) Felt.zero 104;
  reject "extent" (fun () -> at 18 0);
  record 19 2 (ptr s 0) Felt.zero 0;
  reject "Unknown byte operation" (fun () -> at 19 0);
  record 20 1 (ptr s 0) (ptr b.base 0) 1;
  reject "ordinary non-temporary" (fun () -> at 20 0);
  Vm.write vm b.base 4 Felt.zero;
  reject "Inconsistent auto-deduction" (fun () -> Resources.verify_auto_deductions vm);
  let r,desc = fresh () in
  let source = Vm.add_segment r.vm in
  List.iteri (fun i v -> Vm.write r.vm desc.base i v)
    [Felt.of_int 1; ptr source 0; ptr source 0; Felt.zero];
  Vm.write r.vm desc.base 8 (Felt.of_int 1);
  reject "Inconsistent auto-deduction" (fun () -> Resources.verify_auto_deductions r.vm);
  let r,desc = fresh () in
  let source = Vm.add_segment r.vm in
  List.iteri (fun i v -> Vm.write r.vm desc.base i v)
    [Felt.of_int 1; ptr source 0; ptr source 0; Felt.zero];
  r.vm.pq_byte_work <- Pq_byte_span.max_work - 63;
  reject "execution budget exhausted" (fun () -> Deduce.deduce_cell r.vm desc.base 4);
  let r,desc = fresh () in
  Vm.write r.vm desc.base 2 Felt.zero;
  reject "Incomplete" (fun () -> Finalize.end_run r ~secure:true ~allow_missing:false);
  let r,desc = fresh () in
  let tmp = Vm.add_temp_segment r.vm in
  Vm.add_relocation_rule r.vm (ptr tmp 0) (ptr desc.base 0);
  reject "temporary relocation" (fun () -> Finalize.end_run r ~secure:true ~allow_missing:false);
  reject "secure" (fun () -> Runner.initialize {cfg with secure_run=false} prog);
  reject "no Cairo proof" (fun () -> Runner.initialize ~proof:true cfg prog);
  reject "secure" (fun () -> Runner.initialize {cfg with layout="all_cairo"} prog);
  reject "secure" (fun () -> Runner.initialize {cfg with layout="perseverance_" ^ Builtin.bname kind} prog);
  reject "PIE" (fun () -> Pie.write runner ~main:0 ~secure:true ~merge_extra_segments:false "bad.zip")

let () =
  run Builtin.Blake2s_bytes "perseverance_blake2s_byte_ops";
  run Builtin.Blake3_bytes "perseverance_blake3_byte_ops"

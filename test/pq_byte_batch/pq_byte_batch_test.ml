open Cairovm

let program = Program.load_file "../pq_blake3_vm/empty.json"
let fixture ?(gap=false) ?(shared=true) kind =
  let name = Builtin.bname kind in
  let runner = Runner.initialize {Cairo_run.default_config with layout="perseverance_" ^ name}
      {program with builtins=[name]} in
  let vm = runner.vm in
  let b = List.hd vm.builtins in
  let make bytes gap =
    let seg = Vm.add_segment vm in
    Bytes.iteri (fun i c -> if not (gap && i = 100) then Vm.write vm seg i (Felt.of_int (Char.code c))) bytes;
    Vm.watch_segment vm seg (Bytes.length bytes);
    seg in
  let bytes len seed = Bytes.init len (fun i -> Char.chr ((29*i + seed) land 255)) in
  let heads = Array.init 4 (fun i -> bytes (if i < 2 then 58 else 25) (i+33)) in
  let bodies = [|bytes 4097 8;bytes 4300 19|] in
  let bodysegs = Array.mapi (fun i bytes -> make bytes (i=1 && gap)) bodies in
  Array.iteri (fun i head ->
    let headseg = make head false in
    let index = i mod 2 in
    let suffix = if not shared && i=2 then make bodies.(index) false else bodysegs.(index) in
    List.iteri (fun j value -> Vm.write vm b.base (36*i+j) value)
      [Felt.reloc headseg 0; Felt.of_int (Bytes.length head); Felt.reloc suffix 0;
       Felt.of_int (Bytes.length bodies.(index))]) heads;
  let get lane i = Deduce.deduce_builtin vm b b.base (36*lane+4+i) in
  let expected i = Pq_byte_hash.digest ~blake3:(kind=Builtin.Blake3_bytes) (Bytes.cat heads.(i) bodies.(i mod 2)) in
  vm,b,get,expected,bodysegs

let rejects f = match f () with
  | exception Errors.Vm_error _ -> ()
  | _ -> failwith "malformed execution accepted"

let () =
  List.iter (fun kind ->
    let vm,_,get,expected,_ = fixture kind in
    for lane=0 to 3 do Bytes.iteri (fun i c -> assert(get lane i = Felt.of_int(Char.code c))) (expected lane) done;
    assert(vm.pq_blake2s_batches = (if kind=Builtin.Blake2s_bytes then 1 else 0));
    assert(vm.pq_byte_work = 2*(4097+4300)+2*(58+25));
    ignore(get 3 20);
    assert(vm.pq_byte_work = 2*(4097+4300)+2*(58+25))) [Builtin.Blake2s_bytes;Builtin.Blake3_bytes];
  let vm,_,get,expected,body = fixture ~gap:true Builtin.Blake2s_bytes in
  assert(get 0 0 = Felt.of_int(Char.code(Bytes.get (expected 0) 0)));
  assert(vm.pq_blake2s_batches=0 && vm.pq_byte_work=58+4097);
  assert(Bytes.get vm.watched.(body.(1)) 100='\000');
  Vm.write vm body.(1) 100 (Felt.of_int ((29*100+19) land 255));
  assert(get 1 0 = Felt.of_int(Char.code(Bytes.get (expected 1) 0)));
  let vm,_,get,_,_ = fixture ~shared:false Builtin.Blake2s_bytes in
  ignore(get 0 0); assert(vm.pq_blake2s_batches=0 && vm.pq_byte_work=58+4097);
  let vm,_,get,_,_ = fixture Builtin.Blake2s_bytes in
  vm.pq_byte_work <- Pq_byte_span.max_work - (58+4097);
  ignore(get 0 0); assert(vm.pq_blake2s_batches=0 && vm.pq_byte_work=Pq_byte_span.max_work);
  rejects(fun () -> get 1 0);
  for lane=0 to 3 do
    let vm,b,get,expected,_ = fixture Builtin.Blake2s_bytes in
    let wrong = Char.code(Bytes.get (expected lane) 16) lxor 1 in
    Vm.write vm b.base (36*lane+4+16) (Felt.of_int wrong);
    ignore(get 0 0);
    assert(vm.pq_blake2s_batches=1);
    rejects(fun () -> Resources.verify_auto_deductions vm)
  done

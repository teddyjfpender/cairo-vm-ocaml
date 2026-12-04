open Cairovm

let program = { (Program.load_file "../pq_blake3_vm/empty.json") with builtins=["pq_wots_chain"] }
let config = { Cairo_run.default_config with layout="perseverance_wots_chain" }
let reject f = match f () with
  | exception Errors.Vm_error _ -> () | _ -> failwith "unexpected acceptance"

let () =
  reject (fun () -> Runner.initialize {config with layout="starknet"} program);
  reject (fun () -> Runner.initialize {config with secure_run=false} program);
  let vm = (Runner.initialize config program).vm in
  let builtin = List.hd vm.builtins in
  let input bytes =
    let seg = Vm.add_segment vm in
    String.iteri (fun i c -> Vm.write vm seg i (Felt.of_int (Char.code c))) bytes;
    Felt.reloc seg 0 in
  let seed = String.init 16 Char.chr and addr = String.make 22 'a' and node = String.make 16 'z' in
  let seed_ptr = input seed and addr_ptr = input addr and node_ptr = input node in
  let record lane digit =
    List.iteri (fun i v -> Vm.write vm builtin.base (20*lane+i) v)
      [seed_ptr; addr_ptr; node_ptr; Felt.of_int digit] in
  let get lane n = Deduce.deduce_builtin vm builtin builtin.base (20*lane+4+n) in
  for digit = 0 to 15 do
    record digit digit;
    let a = Bytes.of_string addr and expected = ref node in
    for j = digit to 14 do
      Bytes.set_int32_be a 18 (Int32.of_int j);
      expected := String.sub (Sha256.digest (seed ^ String.make 48 '\000' ^ Bytes.to_string a ^ !expected)) 0 16
    done;
    let portable = Bytes.create 16 in
    let state = Sha256.compress Sha256.iv (Array.init 16 (fun i ->
      if i < 4 then Option.get (Int32.unsigned_to_int (String.get_int32_be seed (4*i))) else 0)) in
    Pq_wots_chain.portable_chain state addr node digit portable;
    assert (Bytes.to_string portable = !expected);
    let before = vm.pq_byte_work in
    for i = 15 downto 0 do assert (get digit i = Felt.of_int (String.get_uint8 !expected i)) done;
    assert (vm.pq_byte_work - before = (16-digit)*64)
  done;
  record 16 16;
  reject (fun () -> get 16 0)

let () =
  let program = {program with builtins=["pq_slh_thash"]} in
  let config = {config with layout="perseverance_slh_thash"} in
  reject (fun () -> Runner.initialize {config with layout="starknet"} program);
  reject (fun () -> Runner.initialize ~proof:true config program);
  reject (fun () -> Runner.initialize {config with secure_run=false} program);
  let vm = (Runner.initialize config program).vm in
  let b = List.hd vm.builtins in
  let input s =
    let seg = Vm.add_segment vm in
    String.iteri (fun i c -> Vm.write vm seg i (Felt.of_int (Char.code c))) s;
    Felt.reloc seg 0 in
  let seed = String.make 16 's' and addr = String.make 22 'a' in
  let seed_ptr = input seed and addr_ptr = input addr in
  let record ?(key=seed_ptr) lane nodes count =
    List.iteri (fun i v -> Vm.write vm b.base (20*lane+i) v)
      [key; addr_ptr; nodes; Felt.of_int count] in
  let get lane i = Deduce.deduce_builtin vm b b.base (20*lane+4+i) in
  List.iteri (fun lane n ->
    let nodes = String.init (16*n) (fun i -> Char.chr (i land 255)) in
    record lane (input nodes) n;
    let expected = Sha256.digest (seed ^ String.make 48 '\000' ^ addr ^ nodes) in
    let before = vm.pq_byte_work in
    for i = 15 downto 0 do assert (get lane i = Felt.of_int (String.get_uint8 expected i)) done;
    assert (vm.pq_byte_work - before = 64 * (1 + (22 + 16*n + 72)/64))
  ) [1; 2; 14; 35];
  record 4 (input "") 3;
  reject (fun () -> get 4 0);
  record 5 (input "short") 2;
  reject (fun () -> get 5 0);
  let nodes = String.make 16 'n' in
  List.iteri (fun i key ->
    let lane = 6 + i in
    record ~key:(input key) lane (input nodes) 1;
    let expected = Sha256.digest (key ^ String.make 48 '\000' ^ addr ^ nodes) in
    for j = 0 to 15 do assert (get lane j = Felt.of_int (String.get_uint8 expected j)) done
  ) [String.make 16 't'; seed]

let () =
  let vm = (Runner.initialize config program).vm in
  let seg = Vm.add_segment vm in
  Vm.write vm seg 3 (Felt.of_int 42);
  let bytes = String.init 256 Char.chr in
  assert (Vm.append_bytes vm seg bytes = Felt.reloc seg 4);
  assert (Vm.append_bytes vm seg "" = Felt.reloc seg 260);
  assert (Vm.read vm seg 3 = Felt.of_int 42);
  String.iteri (fun i c -> assert (Vm.read vm seg (4+i) = Felt.of_int (Char.code c))) bytes;
  reject (fun () -> Vm.write vm seg 4 (Felt.of_int 1));
  List.iter (fun s -> reject (fun () -> Vm.append_bytes vm s bytes))
    [0; 1; -1; (List.hd vm.builtins).base; vm.nsegs]

let () =
  let program = {program with builtins=["pq_wots_chain"; "pq_slh_thash"]} in
  let config = {config with layout="perseverance_slh_sha2"} in
  reject (fun () -> Runner.initialize ~proof:true config program);
  reject (fun () -> Runner.initialize {config with layout="starknet"} program);
  reject (fun () -> Runner.initialize {config with secure_run=false} program);
  let vm = (Runner.initialize config program).vm in
  let ptr = Felt.reloc (Vm.add_byte_segment vm (String.make 22 'x')) 0 in
  let descriptor kind last =
    let b = List.find (fun b -> b.Builtin.kind = kind) vm.builtins in
    List.iteri (fun i v -> Vm.write vm b.base i v) [ptr; ptr; ptr; Felt.of_int last];
    fun () -> Deduce.deduce_builtin vm b b.base 4 in
  let chain = descriptor Builtin.Wots_chain 15 and thash = descriptor Builtin.Slh_thash 1 in
  vm.pq_byte_work <- Pq_byte_span.max_work - 128;
  assert (chain () = Felt.of_int (Char.code 'x'));
  reject thash;
  assert (vm.pq_byte_work = Pq_byte_span.max_work - 64)

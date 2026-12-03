open Cairovm

let setup () =
  let vm = Vm.create ~trace:false in
  let seg = Vm.add_segment vm in
  vm, {Builtin.kind=Blake3; base=seg; stop_ptr=(-1); cache=[||]}

let () =
  let vm, b = setup () in
  let rng = Random.State.make [|0x2934|] in
  for instance = 0 to 1023 do
    let words = Array.init 28 (fun _ ->
      Random.State.bits rng lor (Random.State.int rng 4 lsl 30)) in
    words.(26) <- Random.State.int rng 65;
    words.(27) <- Random.State.int rng 128;
    let base = 44 * instance in
    Array.iteri (fun i word -> Vm.write vm b.base (base+i) (Felt.of_int word)) words;
    let expected = Pq_blake3.compress_portable (Array.sub words 0 8) (Array.sub words 8 16)
      ~counter_lo:words.(24) ~counter_hi:words.(25) ~block_len:words.(26) ~flags:words.(27) in
    let first = Random.State.int rng 16 in
    for j = 0 to 15 do
      let i = (first + j) mod 16 in
      assert (Deduce.deduce_builtin vm b b.base (base+28+i) = Felt.of_int expected.(i));
    done
  done;
  let vm, b = setup () in
  assert (Deduce.deduce_builtin vm b b.base (44*1000000+28) = Felt.empty);
  assert (Array.length b.cache = 0);
  Vm.write vm b.base 5 (Felt.of_int (-1));
  assert (Deduce.deduce_builtin vm b b.base 28 = Felt.empty);
  assert (Array.length b.cache = 0);
  Vm.write vm b.base 15 (Felt.reloc 1 0);
  match Deduce.deduce_builtin vm b b.base 43 with
  | exception Errors.Vm_error msg -> assert (msg = "Builtin 0: expected integer at 0:15")
  | _ -> failwith "unassigned inputs must preserve relocatable diagnostics"

open Cairovm

let () =
  let vm = Vm.create ~trace:false in
  assert (match Vm.add_byte_segment vm "x" with
    | exception Invalid_argument _ -> vm.nsegs = 0
    | _ -> false);
  ignore (Vm.add_segment vm);
  ignore (Vm.add_segment vm);
  List.iter (fun size ->
    let data = String.init size (fun i -> Char.chr (i land 255)) in
    let old = Vm.add_segment vm in
    String.iteri (fun i c -> Vm.write vm old i (Felt.of_int (Char.code c))) data;
    let fresh = Vm.add_byte_segment vm data in
    assert (Vm.used_size vm fresh = Vm.used_size vm old);
    for i = 0 to size do assert (Vm.read vm old i = Vm.read vm fresh i) done;
    if size > 0 then begin
      Vm.write vm fresh 0 Felt.zero;
      assert (match Vm.write vm fresh 0 Felt.one with exception Errors.Vm_error _ -> true | _ -> false)
    end;
    Vm.write vm fresh (size+2) Felt.one;
    assert (Vm.read vm fresh (size+1) = Felt.empty);
    assert (Vm.used_size vm fresh = size+3))
    [0; 1; 15; 16; 17; 255; 256; 257; 4097; 185479]

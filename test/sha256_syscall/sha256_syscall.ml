open Cairovm

let run mutate =
  let vm = Vm.create ~trace:false in
  let segment = Vm.add_segment vm in
  let put i w = Option.iter (Vm.write vm segment i) (mutate i (Felt.small w)) in
  Array.iteri put Sha256.iv;
  for i = 0 to 15 do put (8+i) (if i = 0 then 0x61626380 else if i = 15 then 24 else 0) done;
  let out = Os_sha.process vm Os_sha.Sha256 (Felt.reloc segment 0) (Felt.reloc segment 8) in
  Array.init 8 (fun i -> Hintrt.u32 (Hintrt.z_at vm out i))

let () =
  let expected = [|0xba7816bf; 0x8f01cfea; 0x414140de; 0x5dae2223;
                   0xb00361a3; 0x96177a9c; 0xb410ff61; 0xf20015ad|] in
  assert (run (fun _ w -> Some w) = expected);
  List.iter (fun bad -> List.iter (fun pos ->
    match run (fun i w -> if i = pos then bad else Some w) with
    | exception Errors.Vm_error _ -> ()
    | _ -> failwith "invalid SHA-256 operand accepted") [0; 23])
    [None; Some (Felt.reloc 0 0); Some (Felt.small 0x100000000);
     Some (Felt.of_z (Z.shift_left Z.one 128))]

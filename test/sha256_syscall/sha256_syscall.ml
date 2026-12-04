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

external native_available : unit -> bool = "cvm_sha256_available" [@@noalloc]
external fused_chain : int array -> string -> string -> int -> bytes -> bool
  = "cvm_slh_sha2_chain" [@@noalloc]

(* Build each reference round as a complete SHA-256 message, so the test also
   checks the fused routine's midstate handling, padding and address encoding. *)
let () =
  if native_available () then begin
    let rng = Random.State.make [|128; 256|] in
    let random_bytes n = String.init n (fun _ -> Char.chr (Random.State.int rng 256)) in
    for _case = 1 to 64 do
      let prefix = random_bytes 16 ^ String.make 48 '\000' in
      let words = Array.init 16 (fun i ->
        Option.get (Int32.unsigned_to_int (String.get_int32_be prefix (4*i)))) in
      let state = Sha256.compress Sha256.iv words in
      let address = random_bytes 22 and node = random_bytes 16 in
      for first = 0 to 15 do
        let expected = ref node and addr = Bytes.of_string address in
        for round = first to 14 do
          Bytes.set_int32_be addr 18 (Int32.of_int round);
          expected := String.sub (Sha256.digest (prefix ^ Bytes.to_string addr ^ !expected)) 0 16
        done;
        let result = Bytes.create 16 in
        assert (fused_chain state address node first result);
        assert (Bytes.to_string result = !expected)
      done;
      let reject s a n i out =
        let before = Bytes.copy out in
        assert (not (fused_chain s a n i out));
        assert (out = before)
      in
      let out = Bytes.make 16 'x' in
      reject state address node (-1) out;
      reject state address node 16 out;
      reject [||] address node 0 out;
      reject (Array.make 8 0x100000000) address node 0 out;
      reject state "" node 0 out;
      reject state address "" 0 out;
      reject state address node 0 (Bytes.create 15)
    done
  end

let () =
  let rng = Random.State.make [|256; 512|] in
  let word _ = Int64.to_int (Int64.logand (Random.State.bits64 rng) 0xffffffffL) in
  for _case = 1 to 128 do
    let state = Array.init 8 word and block = Array.init 16 word in
    assert (Sha256.compress state block = Sha256.portable_compress state block)
  done

external seeded_hash : int array -> string -> bytes -> bool = "cvm_slh_sha2_thash" [@@noalloc]

let () =
  if native_available () then begin
    let seed_block = String.init 64 Char.chr in
    let words = Array.init 16 (fun i ->
      Option.get (Int32.unsigned_to_int (String.get_int32_be seed_block (4*i)))) in
    let state = Sha256.portable_compress Sha256.iv words in
    List.iter (fun length ->
      let input = String.init length (fun i -> Char.chr ((19*i) land 255)) in
      let out = Bytes.create 16 in
      assert (seeded_hash state input out);
      assert (Bytes.to_string out = String.sub (Sha256.digest (seed_block ^ input)) 0 16))
      [0; 1; 38; 54; 55; 56; 63; 64; 65; 119; 120; 128; 246; 582]
  end

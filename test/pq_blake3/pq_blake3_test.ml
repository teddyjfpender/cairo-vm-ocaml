open Cairovm.Pq_blake3

let mask = 0xffff_ffff
let iv = [|0x6a09e667; 0xbb67ae85; 0x3c6ef372; 0xa54ff53a;
           0x510e527f; 0x9b05688c; 0x1f83d9ab; 0x5be0cd19|]

let hex words =
  let buf = Buffer.create 128 in
  Array.iter (fun w ->
    for n = 0 to 3 do Printf.bprintf buf "%02x" ((w lsr (8*n)) land 255) done
  ) words;
  Buffer.contents buf

(* Tree construction belongs only to the vector harness. Each leaf contains at
   most 1024 bytes, with message bytes cycling through 0..250 as in the corpus. *)
let xof compression length =
  let cv out = Array.sub out 0 8 in
  let rec subtree start size is_root =
    let root = if is_root then 8 else 0 in
    if size <= 1024 then
      let rec leaf state offset =
        let count = min 64 (size - offset) in
        let block = Array.init 16 (fun i ->
          let w = ref 0 in
          for j = 0 to 3 do
            let k = 4*i + j in
            if k < count then w := !w lor (((start + offset + k) mod 251) lsl (8*j))
          done; !w) in
        let last = offset + count = size in
        let flags = (if offset = 0 then 1 else 0) lor (if last then 2 lor root else 0) in
        let out = compression state block ~counter_lo:(start / 1024) ~counter_hi:0
          ~block_len:count ~flags in
        if last then out else leaf (cv out) (offset + count)
      in leaf iv 0
    else
      let rec largest n = if 2*n < size then largest (2*n) else n in
      let left = largest 1024 in
      let message = Array.append (cv (subtree start left false))
        (cv (subtree (start+left) (size-left) false)) in
      compression iv message ~counter_lo:0 ~counter_hi:0 ~block_len:64 ~flags:(4 lor root)
  in hex (subtree 0 length true)

let check_reference compression =
  List.iter (fun (length,expected) -> assert (xof compression length = expected)) Vectors.official;
  Array.iteri (fun seed expected ->
    let cv = Array.init 8 (fun i -> 0x9e3779b9 * (i+seed+1) land mask) in
    let msg = Array.init 16 (fun i -> 0x85ebca6b * (3*i+seed+7) land mask) in
    let lengths = [|0;1;3;15;31;32;63;64|] and flags = [|0;1;2;4;8;16;32;127|] in
    assert (hex (compression cv msg ~counter_lo:(0x80000000+seed) ~counter_hi:(mask-seed)
      ~block_len:lengths.(seed) ~flags:flags.(seed)) = expected)
  ) Vectors.raw

let () =
  check_reference compress;
  check_reference compress_portable;
  let rng = Random.State.make [|0x13;0x37|] in
  let word () = Random.State.bits rng lor ((Random.State.bits rng land 3) lsl 30) in
  for _ = 1 to 2048 do
    let cv = Array.init 8 (fun _ -> word ()) and msg = Array.init 16 (fun _ -> word ()) in
    let before = Array.copy cv, Array.copy msg in
    let lo = word () and hi = word () and len = Random.State.int rng 65 and flags = Random.State.int rng 256 in
    let apply f = f cv msg ~counter_lo:lo ~counter_hi:hi ~block_len:len ~flags in
    assert (apply compress = apply compress_portable);
    assert ((cv,msg) = before)
  done;
  let bad f = match f () with _ -> assert false | exception Invalid_argument _ -> () in
  let valid = Array.make 16 0 in
  List.iter (fun f ->
    let run cv m l h n flags = f cv m ~counter_lo:l ~counter_hi:h ~block_len:n ~flags in
    bad (fun () -> run [||] valid 0 0 64 0);
    bad (fun () -> run iv [||] 0 0 64 0);
    bad (fun () -> run iv (Array.make 16 (-1)) 0 0 64 0);
    bad (fun () -> run iv valid 0 (mask+1) 64 0);
    bad (fun () -> run iv valid 0 0 65 0);
    bad (fun () -> run iv valid 0 0 0 256)
  ) [compress; compress_portable]

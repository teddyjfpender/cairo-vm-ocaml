open Cairovm

let hex data =
  let buf = Buffer.create (2 * Bytes.length data) in
  Bytes.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) data;
  Buffer.contents buf

let official () =
  List.iter (fun (n, b3, b2) ->
    let data = Bytes.init n (fun i -> Char.chr (i mod 251)) in
    List.iter (fun (blake3, expected) ->
      if hex (Pq_byte_hash.digest ~blake3 data) <> expected then
        failwith (Printf.sprintf "digest mismatch at length %d (blake3=%b)" n blake3))
      [true,b3; false,b2]) Vectors.cases

(* Aggregate of the two independent reference answers for every test, in
   order: BLAKE3 1.8.3 portable C hasher, then Python hashlib.blake2s.
   MD5 is used only as a compact checksum for the 16 KiB test transcript. *)
let random_inputs () =
  let seed = ref 981477 in
  let next () = seed := (!seed * 1103515245 + 12345) land 0x7fffffff; !seed in
  let transcript = Buffer.create (256 * 64) in
  for _i = 1 to 256 do
    let data = Bytes.init (next () mod 20000) (fun _ -> Char.chr ((next () lsr 16) land 255)) in
    let original = Bytes.copy data in
    List.iter (fun blake3 ->
      Buffer.add_bytes transcript (Pq_byte_hash.digest ~blake3 data)) [true;false];
    if not (Bytes.equal original data) then failwith "mutated input"
  done;
  if Digest.(to_hex (string (Buffer.contents transcript))) <> "40360fa72c35bd09e8be61eef594a79e" then
    failwith "random digest transcript mismatch"

let () = official (); random_inputs ()

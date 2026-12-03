external digest_into : bool -> bytes -> bytes -> unit = "cvm_pq_byte_digest" [@@noalloc]

let digest ~blake3 input =
  let output = Bytes.create 32 in
  digest_into blake3 input output;
  output

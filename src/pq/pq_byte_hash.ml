external digest_into : bool -> bytes -> bytes -> unit = "cvm_pq_byte_digest" [@@noalloc]

let digest ~blake3 input =
  let output = Bytes.create 32 in
  digest_into blake3 input output;
  output

external sha3_384_into : bytes -> bytes -> unit = "cvm_pq_sha3_384" [@@noalloc]

let sha3_384 input =
  let output = Bytes.create 48 in
  sha3_384_into input output;
  output

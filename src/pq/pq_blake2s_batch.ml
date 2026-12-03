external digest_into : (bytes * bytes) array -> bytes array -> bool =
  "cvm_pq_blake2s_batch_into" [@@noalloc]

let digest pairs =
  if Array.length pairs <> 4 then invalid_arg "BLAKE2s batch requires four messages";
  let outputs = Array.init 4 (fun _ -> Bytes.create 32) in
  if not (digest_into pairs outputs) then invalid_arg "Invalid BLAKE2s batch";
  outputs

(** Return the 32 raw bytes of the unkeyed BLAKE3 (true) or BLAKE2s-256
    (false) digest over exactly the supplied bytes, in standard digest order. *)
val digest : blake3:bool -> bytes -> bytes

val sha3_384 : bytes -> bytes

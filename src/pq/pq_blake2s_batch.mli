(** Four independent unkeyed BLAKE2s-256 messages, one per pair of byte
    strings. Each digest covers left followed by right in that order. *)
val digest : (bytes * bytes) array -> bytes array

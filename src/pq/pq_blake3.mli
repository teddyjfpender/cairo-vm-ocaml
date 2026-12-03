(** BLAKE3 compression for the experimental Perseverance profile. Inputs and results
    are unsigned 32-bit words, with a split 64-bit counter. [block_len] is 0..64
    and [flags] is a byte. Both functions return sixteen words and preserve inputs. *)
val compress : int array -> int array -> counter_lo:int -> counter_hi:int ->
  block_len:int -> flags:int -> int array

(** Scalar OCaml implementation with the same calling convention. *)
val compress_portable : int array -> int array -> counter_lo:int -> counter_hi:int ->
  block_len:int -> flags:int -> int array

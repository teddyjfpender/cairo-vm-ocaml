(* A failed lookahead has no effects. A successful batch contains four independent digests. *)
val try_digest : Vm.vm -> Builtin.builtin -> int -> bytes array option

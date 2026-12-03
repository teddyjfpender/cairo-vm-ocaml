(** Execution-only two-span ABI. Source cells use ordinary Cairo write-once memory. *)
val max_instances : int
val max_message : int
val max_work : int
val digest : Vm.vm -> Builtin.builtin -> int -> bytes option

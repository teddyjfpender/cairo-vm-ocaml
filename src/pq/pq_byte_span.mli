(** Execution-only two-span ABI. Source cells use ordinary Cairo write-once memory. *)
val max_instances : int
val max_message : int
val max_work : int
val digest : Vm.vm -> Builtin.builtin -> int -> bytes option

val max_ops : int
val ops : Vm.vm -> Builtin.builtin -> int -> Felt.t array option

val span : Vm.vm -> Felt.t -> Felt.t -> int * int * int
val mark : Vm.vm -> int -> int -> int -> unit
val copy_span : Segment.seg -> int -> int -> bytes -> int -> int

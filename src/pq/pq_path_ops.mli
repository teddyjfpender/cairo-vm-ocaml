val max_instances : int
val run : Vm.vm -> Builtin.builtin -> int -> (Builtin.builtin -> int -> Felt.t) -> Felt.t array option

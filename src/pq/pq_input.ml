let hint =
  "ids.input_size = len(program_input[\"profiled_state_v1\"])\n" ^
  "ids.input = segments.gen_arg(program_input[\"profiled_state_v1\"])"

let bind vm ctx seg length =
  Hintrt.set_val vm ctx "input" (Felt.reloc seg 0);
  Hintrt.set_val vm ctx "input_size" (Felt.of_int length)

let assign vm ctx bytes =
  bind vm ctx (Vm.add_byte_segment vm bytes) (String.length bytes)

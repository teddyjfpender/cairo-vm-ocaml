%builtins output range_check bitwise keccak blake2s_bytes sha3_384_bytes
func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: felt*, keccak_ptr: felt*,
    blake2s_bytes_ptr: felt*, sha3_384_bytes_ptr: felt*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    // A declared and partly supplied digest with no output read by the program.
    assert sha3_384_bytes_ptr[0] = cast(input, felt);
    let sha3_384_bytes_ptr = sha3_384_bytes_ptr + 52;
    return ();
}

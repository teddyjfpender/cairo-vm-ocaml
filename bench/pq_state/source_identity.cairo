%builtins output range_check bitwise keccak
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin, KeccakBuiltin
from pq_os.hash import hash
from pstc.node_hash import copy

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    let (digest) = hash(input[13], input, input_size, 1048576);
    copy(digest, output_ptr, 32);
    let output_ptr = output_ptr + 32;
    return ();
}

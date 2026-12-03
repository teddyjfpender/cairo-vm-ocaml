from starkware.cairo.common.cairo_builtins import BitwiseBuiltin, KeccakBuiltin
from pstc.bounds import assert_nn_le
from span import span_digest

func hash{range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}(
    algorithm: felt, bytes: felt*, size: felt, maximum: felt
) -> (out: felt*) {
    alloc_locals;
    assert_nn_le(maximum, 2**32 - 1);
    assert_nn_le(size, maximum);
    local range_check_ptr = range_check_ptr;
    let (out) = span_digest(algorithm, bytes, size, bytes, 0);
    return (out=out);
}

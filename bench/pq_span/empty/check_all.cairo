%builtins output range_check bitwise keccak
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin, KeccakBuiltin
from starkware.cairo.common.memcpy import memcpy
from pq_os.frame import cached_empty
from suite import SUITE

func heights{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}(
    kind: felt, height: felt
) {
    alloc_locals;
    if (height == 257) {
        return ();
    }
    let (local digest) = cached_empty(SUITE, kind, height);
    memcpy(output_ptr, digest, 32);
    let output_ptr = output_ptr + 32;
    return heights(kind, height + 1);
}

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}() {
    heights(2, 0);
    return heights(3, 0);
}

func bad_height{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}() {
    let (_) = cached_empty(SUITE, 2, 257);
    return ();
}

func bad_suite{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}() {
    let (_) = cached_empty(3 - SUITE, 2, 0);
    return ();
}

func bad_kind{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*, keccak_ptr: KeccakBuiltin*}() {
    let (_) = cached_empty(SUITE, 4, 0);
    return ();
}

// Two spans permit hashing the PSTC header and the payload directly from immutable memory.
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.memcpy import memcpy
from suite import SUITE

func span_digest{bitwise_ptr: BitwiseBuiltin*}(
    algorithm: felt, prefix: felt*, prefix_len: felt, data: felt*, data_len: felt
) -> (out: felt*) {
    alloc_locals;
    assert algorithm = SUITE;
    let instance = cast(bitwise_ptr, felt*);
    assert instance[0] = cast(prefix, felt);
    assert instance[1] = prefix_len;
    assert instance[2] = cast(data, felt);
    assert instance[3] = data_len;
    // Materialize an ordinary immutable array. Later spans can consume a digest
    // without recursively invoking a builtin or reading an uninitialized cell.
    let (local out) = alloc();
    memcpy(out, instance + 4, 32);
    let bitwise_ptr = cast(instance + 36, BitwiseBuiltin*);
    return (out=out);
}

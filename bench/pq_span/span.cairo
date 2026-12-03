// Two spans permit hashing the PSTC header and the payload directly from immutable memory.
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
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
    tempvar out: felt* = new (
        instance[4], instance[5], instance[6], instance[7],
        instance[8], instance[9], instance[10], instance[11],
        instance[12], instance[13], instance[14], instance[15],
        instance[16], instance[17], instance[18], instance[19],
        instance[20], instance[21], instance[22], instance[23],
        instance[24], instance[25], instance[26], instance[27],
        instance[28], instance[29], instance[30], instance[31],
        instance[32], instance[33], instance[34], instance[35],
    );
    let bitwise_ptr = cast(instance + 36, BitwiseBuiltin*);
    return (out=out);
}

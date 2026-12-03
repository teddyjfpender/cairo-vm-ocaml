from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from suite import SUITE

// This verifier compares or publishes digest bytes but never uses them as a
// new input span. Parent links always come from independently checked payloads.
func span_digest{bitwise_ptr: BitwiseBuiltin*}(
    algorithm: felt, prefix: felt*, prefix_len: felt, data: felt*, data_len: felt
) -> (out: felt*) {
    assert algorithm = SUITE;
    let instance = cast(bitwise_ptr, felt*);
    assert instance[0] = cast(prefix, felt);
    assert instance[1] = prefix_len;
    assert instance[2] = cast(data, felt);
    assert instance[3] = data_len;
    let bitwise_ptr = cast(instance + 36, BitwiseBuiltin*);
    return (out=instance + 4);
}

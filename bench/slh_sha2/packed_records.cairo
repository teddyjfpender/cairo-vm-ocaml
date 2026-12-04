// Compression-check benchmark. The driver supplies groups from a verified signature.
%builtins range_check bitwise
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.cairo_sha256.sha256_utils import finalize_sha256

func groups{range_check_ptr, bitwise_ptr: BitwiseBuiltin*}(i: felt, count: felt) {
    alloc_locals;
    if (i == count) {
        return ();
    }
    let (local start) = alloc();
    local size;
    %{
        group = program_input["groups"][ids.i]
        ids.size = len(group) * 32
        segments.write_arg(ids.start, [w for row in group for w in row])
    %}
    finalize_sha256(start, start + size);
    return groups(i + 1, count);
}

func main{range_check_ptr, bitwise_ptr: BitwiseBuiltin*}() {
    alloc_locals;
    local count;
    %{ ids.count = len(program_input["groups"]) %}
    groups(0, count);
    return ();
}

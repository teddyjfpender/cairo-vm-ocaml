from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.math import unsigned_div_rem
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.cairo_sha256.sha256_utils import finalize_sha256
from starkware.cairo.common.memcpy import memcpy
from starkware.cairo.common.memset import memset

func chain{range_check_ptr}(rec: felt*, state: felt*, node: felt*, address: felt*, step: felt) -> (end: felt*, endpoint: felt*) {
    alloc_locals;
    if (step == 15) {
        return (rec, node);
    }
    let (local ah, local al) = unsigned_div_rem(node[0], 65536);
    let (local bh, local bl) = unsigned_div_rem(node[1], 65536);
    let (local ch, local cl) = unsigned_div_rem(node[2], 65536);
    let (local dh, local dl) = unsigned_div_rem(node[3], 65536);
    memcpy(rec, address, 5);
    assert rec[5] = step * 65536 + ah;
    assert rec[6] = al * 65536 + bh;
    assert rec[7] = bl * 65536 + ch;
    assert rec[8] = cl * 65536 + dh;
    assert rec[9] = dl * 65536 + 0x8000;
    memset(rec + 10, 0, 5);
    assert rec[15] = 816;
    memcpy(rec + 16, state, 8);
    %{
        from starkware.cairo.common.cairo_sha256.sha256_utils import compute_message_schedule, sha2_compress_function
        output = sha2_compress_function(memory.get_range(ids.state, 8), compute_message_schedule(memory.get_range(ids.rec, 16)))
        if program_input.get("corrupt") and ids.step == 7:
            output[0] ^= 1
        segments.write_arg(ids.rec + 24, output)
    %}
    return chain(rec + 32, state, rec + 24, address, step + 1);
}


// Write base-16 digits most significant first and accumulate the WOTS checksum.
func nibbles{range_check_ptr}(value: felt, end: felt*, count: felt, checksum: felt) -> (sum: felt) {
    if (count == 0) {
        assert value = 0;
        return (checksum,);
    }
    let (q, digit) = unsigned_div_rem(value, 16);
    assert [end - 1] = digit;
    return nibbles(q, end - 1, count - 1, checksum + 15 - digit);
}

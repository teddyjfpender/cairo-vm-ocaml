// Fixed SHA2-128s WOTS+ relation for a zero public seed, address and input node.
// The hint supplies compression outputs. finalize_sha256 checks every record.
%builtins output range_check bitwise

from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.math import unsigned_div_rem
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.cairo_sha256.sha256_utils import finalize_sha256
from starkware.cairo.common.memcpy import memcpy
from starkware.cairo.common.memset import memset

func chain{range_check_ptr}(rec: felt*, state: felt*, node: felt*, step: felt) -> (end: felt*) {
    alloc_locals;
    if (step == 15) {
        return (rec,);
    }
    let (local ah, local al) = unsigned_div_rem(node[0], 65536);
    let (local bh, local bl) = unsigned_div_rem(node[1], 65536);
    let (local ch, local cl) = unsigned_div_rem(node[2], 65536);
    let (local dh, local dl) = unsigned_div_rem(node[3], 65536);
    memset(rec, 0, 5);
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
    return chain(rec + 32, state, rec + 24, step + 1);
}

func main{output_ptr: felt*, range_check_ptr, bitwise_ptr: BitwiseBuiltin*}() {
    alloc_locals;
    let (local records) = alloc();
    let (local node) = alloc();
    memset(node, 0, 4);
    // SHA-256 IV compressed with the 64-byte zero public-seed prefix.
    tempvar state = new (0xda5698be, 0x17b9b469, 0x62335799, 0x779fbeca, 0x8ce5d491, 0xc0d26243, 0xbafef9ea, 0x1837a9d8);
    let (local end) = chain(records, cast(state, felt*), node, 0);
    finalize_sha256(records, end);
    memcpy(output_ptr, end - 8, 4);
    let output_ptr = output_ptr + 4;
    return ();
}

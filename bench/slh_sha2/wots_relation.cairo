from starkware.cairo.common.math import unsigned_div_rem

// The quotient and remainder are 16-bit limbs. Three range-check cells suffice:
// hi and lo are nonnegative, lo + 2^128 - 2^16 bounds lo, and the input
// is a u32 constrained by the SHA checker or the fixed initial node.
func split_word{range_check_ptr}(word: felt) -> (hi: felt, lo: felt) {
    let hi = [range_check_ptr];
    let lo = [range_check_ptr + 1];
    %{ ids.hi, ids.lo = divmod(ids.word, 65536) %}
    assert [range_check_ptr + 2] = lo + (2 ** 128 - 65536);
    assert word = hi * 65536 + lo;
    let range_check_ptr = range_check_ptr + 3;
    return (hi, lo);
}

func chain{range_check_ptr}(rec: felt*, state: felt*, node: felt*, address: felt*, step: felt) -> (end: felt*, endpoint: felt*) {
    alloc_locals;
    if (step == 15) {
        return (rec, node);
    }
    let (local ah, local al) = split_word(node[0]);
    let (local bh, local bl) = split_word(node[1]);
    let (local ch, local cl) = split_word(node[2]);
    let (local dh, local dl) = split_word(node[3]);
    assert rec[0] = address[0];
    assert rec[1] = address[1];
    assert rec[2] = address[2];
    assert rec[3] = address[3];
    assert rec[4] = address[4];
    assert rec[5] = step * 65536 + ah;
    assert rec[6] = al * 65536 + bh;
    assert rec[7] = bl * 65536 + ch;
    assert rec[8] = cl * 65536 + dh;
    assert rec[9] = dl * 65536 + 0x8000;
    assert rec[10] = 0;
    assert rec[11] = 0;
    assert rec[12] = 0;
    assert rec[13] = 0;
    assert rec[14] = 0;
    assert rec[15] = 816;
    assert rec[16] = state[0];
    assert rec[17] = state[1];
    assert rec[18] = state[2];
    assert rec[19] = state[3];
    assert rec[20] = state[4];
    assert rec[21] = state[5];
    assert rec[22] = state[6];
    assert rec[23] = state[7];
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

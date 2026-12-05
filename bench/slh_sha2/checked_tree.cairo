// Byte-oriented inputs match the execution-only SLH descriptors.
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.math import unsigned_div_rem
from wots_relation import nibbles

func copy_node(dst: felt*, src: felt*) {
    assert dst[0] = src[0];
    assert dst[1] = src[1];
    assert dst[2] = src[2];
    assert dst[3] = src[3];
    assert dst[4] = src[4];
    assert dst[5] = src[5];
    assert dst[6] = src[6];
    assert dst[7] = src[7];
    assert dst[8] = src[8];
    assert dst[9] = src[9];
    assert dst[10] = src[10];
    assert dst[11] = src[11];
    assert dst[12] = src[12];
    assert dst[13] = src[13];
    assert dst[14] = src[14];
    assert dst[15] = src[15];
    return ();
}

func pack_node(p: felt*, n: felt, acc: felt) -> (value: felt) {
    if (n == 0) {
        return (acc,);
    }
    return pack_node(p + 1, n - 1, acc * 256 + [p]);
}

func chains{pq_wots_chain_ptr: felt*}(
    seed: felt*, addresses: felt*, nodes: felt*, digits: felt*, count: felt, out: felt*
) {
    if (count == 0) {
        return ();
    }
    assert pq_wots_chain_ptr[0] = cast(seed, felt);
    assert pq_wots_chain_ptr[1] = cast(addresses, felt);
    assert pq_wots_chain_ptr[2] = cast(nodes, felt);
    assert pq_wots_chain_ptr[3] = digits[0];
    copy_node(out, pq_wots_chain_ptr + 4);
    let pq_wots_chain_ptr = pq_wots_chain_ptr + 20;
    return chains(seed, addresses + 22, nodes + 16, digits + 1, count - 1, out + 16);
}

func tweak{pq_slh_thash_ptr: felt*}(seed: felt*, address: felt*, nodes: felt*, count: felt) -> (out: felt*) {
    assert pq_slh_thash_ptr[0] = cast(seed, felt);
    assert pq_slh_thash_ptr[1] = cast(address, felt);
    assert pq_slh_thash_ptr[2] = cast(nodes, felt);
    assert pq_slh_thash_ptr[3] = count;
    let result = pq_slh_thash_ptr + 4;
    let pq_slh_thash_ptr = pq_slh_thash_ptr + 20;
    return (result,);
}

func parent{pq_slh_thash_ptr: felt*}(seed: felt*, address: felt*, left: felt*, right: felt*) -> (out: felt*) {
    alloc_locals;
    let (local pair) = alloc();
    copy_node(pair, left);
    copy_node(pair + 16, right);
    return tweak(seed, address, pair, 2);
}

// The checked thash output supplies 16 bytes in network order.
func message_digits{range_check_ptr}(message: felt*, digits: felt*, count, checksum) -> (sum: felt) {
    if (count == 0) {
        return (checksum,);
    }
    let (hi, lo) = unsigned_div_rem(message[0], 16);
    assert digits[0] = hi;
    assert digits[1] = lo;
    return message_digits(message + 1, digits + 2, count - 1, checksum + 30 - hi - lo);
}

func wots_pk{range_check_ptr, pq_wots_chain_ptr: felt*, pq_slh_thash_ptr: felt*}(
    seed: felt*, addresses: felt*, nodes: felt*, message: felt*, pk_address: felt*
) -> (out: felt*) {
    alloc_locals;
    let (local ends) = alloc();
    let (local digits) = alloc();
    let (sum) = message_digits(message, digits, 16, 0);
    nibbles(sum, digits + 35, 3, 0);
    chains(seed, addresses, nodes, digits, 35, ends);
    let (result) = tweak(seed, pk_address, ends, 35);
    return (result,);
}

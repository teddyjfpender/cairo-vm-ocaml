%builtins output range_check pq_wots_chain pq_slh_thash

from checked_tree import copy_node, pack_node, parent, tweak, wots_pk
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.math import unsigned_div_rem

func write_be{range_check_ptr}(end: felt*, count: felt, value: felt) {
    if (count == 0) {
        assert value = 0;
        return ();
    }
    let (q, b) = unsigned_div_rem(value, 256);
    assert [end - 1] = b;
    return write_be(end - 1, count - 1, q);
}

func address{range_check_ptr}(p: felt*, layer, tree: felt*, kind, leaf, height, index) {
    // Leaf is at most 511, height or WOTS chain number at most 34,
    // and the largest of the 14 FORS tree indices is below 2^16.
    let (leaf_hi, leaf_lo) = unsigned_div_rem(leaf, 256);
    let (idx_hi, idx_lo) = unsigned_div_rem(index, 256);
    address_bytes(p, layer, tree, kind, leaf_hi, leaf_lo, height, idx_hi, idx_lo);
    return ();
}

func address_bytes{range_check_ptr}(p: felt*, layer, tree: felt*, kind, leaf_hi, leaf_lo, height, idx_hi, idx_lo) {
    assert p[0] = layer;
    assert p[1] = tree[0];
    assert p[2] = tree[1];
    assert p[3] = tree[2];
    assert p[4] = tree[3];
    assert p[5] = tree[4];
    assert p[6] = tree[5];
    assert p[7] = tree[6];
    assert p[8] = tree[7];
    assert p[9] = kind;
    assert p[10] = 0;
    assert p[11] = 0;
    assert p[12] = leaf_hi;
    assert p[13] = leaf_lo;
    assert p[14] = 0;
    assert p[15] = 0;
    assert p[16] = 0;
    assert p[17] = height;
    assert p[18] = 0;
    assert p[19] = 0;
    assert p[20] = idx_hi;
    assert p[21] = idx_lo;
    return ();
}

func path{range_check_ptr, pq_slh_thash_ptr: felt*}(
    seed: felt*, layer, tree: felt*, kind, leaf_hi, leaf_lo, height, index, node: felt*, siblings: felt*, remaining
) -> (root: felt*) {
    alloc_locals;
    if (remaining == 0) {
        return (node,);
    }
    let (local addr) = alloc();
    let (local idx, side) = unsigned_div_rem(index, 2);
    let (idx_hi, idx_lo) = unsigned_div_rem(idx, 256);
    address_bytes(addr, layer, tree, kind, leaf_hi, leaf_lo, height, idx_hi, idx_lo);
    if (side == 0) {
        let (next) = parent(seed, addr, node, siblings);
        return path(seed, layer, tree, kind, leaf_hi, leaf_lo, height + 1, idx, next, siblings + 16, remaining - 1);
    }
    let (next) = parent(seed, addr, siblings, node);
    return path(seed, layer, tree, kind, leaf_hi, leaf_lo, height + 1, idx, next, siblings + 16, remaining - 1);
}

func fors_one{range_check_ptr, pq_slh_thash_ptr: felt*}(seed: felt*, tree: felt*, leaf, index, sig: felt*, out: felt*) {
    alloc_locals;
    let (local addr) = alloc();
    let (local leaf_hi, local leaf_lo) = unsigned_div_rem(leaf, 256);
    let (idx_hi, idx_lo) = unsigned_div_rem(index, 256);
    address_bytes(addr, 0, tree, 3, leaf_hi, leaf_lo, 0, idx_hi, idx_lo);
    let (node) = tweak(seed, addr, sig, 1);
    let (root) = path(seed, 0, tree, 3, leaf_hi, leaf_lo, 1, index, node, sig + 16, 12);
    copy_node(out, root);
    return ();
}

func fors{range_check_ptr, pq_slh_thash_ptr: felt*}(seed: felt*, tree: felt*, leaf, dig: felt*, sig: felt*, roots: felt*, i) {
    alloc_locals;
    if (i == 14) {
        return ();
    }
    let (a, local b) = unsigned_div_rem(dig[1], 16);
    fors_one(seed, tree, leaf, 4096 * i + 16 * dig[0] + a, sig, roots);
    fors_one(seed, tree, leaf, 4096 * (i + 1) + 256 * b + dig[2], sig + 208, roots + 16);
    return fors(seed, tree, leaf, dig + 3, sig + 416, roots + 32, i + 2);
}

func chain_addresses{range_check_ptr}(p: felt*, layer, tree: felt*, leaf_hi, leaf_lo, i) {
    if (i == 35) {
        return ();
    }
    address_bytes(p, layer, tree, 0, leaf_hi, leaf_lo, i, 0, 0);
    return chain_addresses(p + 22, layer, tree, leaf_hi, leaf_lo, i + 1);
}

func hypertree{range_check_ptr, pq_wots_chain_ptr: felt*, pq_slh_thash_ptr: felt*}(
    seed: felt*, layer, tree, leaf, sig: felt*, message: felt*
) -> (root: felt*) {
    alloc_locals;
    if (layer == 7) {
        assert tree = 0;
        return (message,);
    }
    let (local addresses) = alloc();
    let (local addr) = alloc();
    let (local tree_bytes) = alloc();
    write_be(tree_bytes + 8, 8, tree);
    let (leaf_hi, leaf_lo) = unsigned_div_rem(leaf, 256);
    chain_addresses(addresses, layer, tree_bytes, leaf_hi, leaf_lo, 0);
    address_bytes(addr, layer, tree_bytes, 1, leaf_hi, leaf_lo, 0, 0, 0);
    let (node) = wots_pk(seed, addresses, sig, message, addr);
    let (local root) = path(seed, layer, tree_bytes, 2, 0, 0, 1, leaf, node, sig + 560, 9);
    let (next_tree, next_leaf) = unsigned_div_rem(tree, 512);
    return hypertree(seed, layer + 1, next_tree, next_leaf, sig + 704, root);
}

func main{output_ptr: felt*, range_check_ptr, pq_wots_chain_ptr: felt*, pq_slh_thash_ptr: felt*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    // PK (32), H_msg (32), then the signature after R (7840).
    assert input_size = 7904;
    let (local roots) = alloc();
    let (local addr) = alloc();
    // FIPS 205 SHA2-128s consumes 21 FORS bytes, seven tree bytes, two leaf bytes.
    let (raw_tree) = pack_node(input + 53, 7, 0);
    let (_, local tree) = unsigned_div_rem(raw_tree, 2 ** 54);
    let (_, local leaf) = unsigned_div_rem(input[60] * 256 + input[61], 512);
    let (local tree_bytes) = alloc();
    write_be(tree_bytes + 8, 8, tree);
    fors(input, tree_bytes, leaf, input + 32, input + 64, roots, 0);
    address(addr, 0, tree_bytes, 4, leaf, 0, 0);
    let (message) = tweak(input, addr, roots, 14);
    let (root) = hypertree(input, 0, tree, leaf, input + 64 + 2912, message);
    copy_node(input + 16, root);
    copy_node(output_ptr, root);
    let output_ptr = output_ptr + 16;
    return ();
}

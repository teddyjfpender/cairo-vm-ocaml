from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.math import unsigned_div_rem
from pq_base.byte_ops import read_be
from pstc.bounds import assert_nn_le
from pstc.node_hash import zeros
from span import span_digest
from prefixes import class_rows, global_rows, storage_rows
from starkware.cairo.common.registers import get_label_location
from suite import SUITE
from types import Key, Pos, Env, Leaf, Frontier, key, eq32, nonzero32, felt32, eq_key, digit, append, zero_pos

// parent 6 denotes a forest root, 1 a binary branch, and 2 an edge.
// Opening the same digest repeatedly is safe: every link is rehashed in context.
func walk{range_check_ptr, bitwise_ptr: BitwiseBuiltin*, tape: felt*, leaf: Leaf*, front: Frontier*}(
    env: Env, pos: Pos, parent: felt, digest: felt*, end: felt*
) -> (domain: felt) {
    alloc_locals;
    // All tape cursors are in the same bounded input segment.
    assert [range_check_ptr] = end-tape-1;
    let range_check_ptr = range_check_ptr+1;
    local op = tape[0];
    let tape = tape + 1;
    if (op == 255) {
        assert front[0] = Frontier(kind=env.kind, owner=env.owner_key, depth=pos.depth,
                                   path=pos.path, parent=parent, digest=digest);
        let front = front + Frontier.SIZE;
        return (domain=op);
    }
    assert [range_check_ptr] = end-tape-4;
    let range_check_ptr = range_check_ptr+1;
    assert tape[0] = 0;
    assert tape[1] = 0;
    assert tape[2] = 0;
    local n = tape[3];
    local p: felt* = tape + 4;
    // Both n bounds share their nonnegative witness.
    assert [range_check_ptr] = n;
    assert [range_check_ptr+1] = 144-n;
    assert [range_check_ptr+2] = end-p-n;
    assert [range_check_ptr+3] = op;
    assert [range_check_ptr+4] = env.kind+2-op;
    let range_check_ptr = range_check_ptr+5;
    let tape = p + n;
    // Each valid domain uses an immutable, previously constructed 58-byte prefix.
    // Invalid domains fail in the dispatch below; bound before reading program data.
    let (actual) = span_digest(SUITE,env.heads + 58*op,58,p-4,n+4);
    eq32(actual,digest);
    if (op == 0) {
        assert n = 2;
        assert p[0]*256 + p[1] = 256 - pos.depth;
        assert parent = 6;
        return (domain=op);
    }
    if (op == 1) {
        assert n = 66;
        assert p[0]*256 + p[1] = 256 - pos.depth;
        // Every incoming path is already constrained to depth 0..256.
        if (pos.depth == 256) {
            assert 1 = 0;
        }
        let (local left) = digit(pos,2,0,1);
        let (local right) = digit(pos,2,1,1);
        walk(env,left,1,p+2,end);
        walk(env,right,1,p+34,end);
        return (domain=op);
    }
    if (op == 2) {
        if (parent == 2) {
            assert 1 = 0;
        }
        assert p[0]*256 + p[1] = 256 - pos.depth;
        local bits = p[2]*256 + p[3];
        assert [range_check_ptr] = bits-1;
        assert [range_check_ptr+1] = 256-pos.depth-bits;
        let range_check_ptr = range_check_ptr+2;
        let (local full,local rem) = unsigned_div_rem(bits,8);
        if (rem == 0) {
            assert n = 36 + full;
        } else {
            assert n = 37 + full;
        }
        let (next) = append(pos,p+4,full,rem);
        walk(env,next,2,p+n-32,end);
        return (domain=op);
    }
    assert pos.depth = 256;
    let (local k) = key(p);
    assert k = pos.path;
    if (op == 3) {
        assert env.kind = 1;
        assert n = 64;
        nonzero32(p+32);
        felt32(p+32);
        assert leaf[0] = Leaf(kind=env.kind,owner=env.owner_key,key=k,data=p);
        let leaf = leaf + Leaf.SIZE;
        return (domain=op);
    }
    if (op == 5) {
        assert env.kind = 3;
        assert n = 96;
        nonzero32(p);
        assert leaf[0] = Leaf(kind=3,owner=env.owner_key,key=k,data=p);
        let leaf = leaf + Leaf.SIZE;
        return (domain=op);
    }
    assert op = 4;
    assert env.kind = 2;
    assert n = 128;
    felt32(p+64);
    assert leaf[0] = Leaf(kind=env.kind,owner=env.owner_key,key=k,data=p);
    let leaf = leaf + Leaf.SIZE;
    let (z) = zero_pos();
    let (heads) = storage_rows(p);
    let (child) = walk(Env(kind=1, owner=p, owner_key=k, heads=heads), z,6,p+96,end);
    // When a storage root is opaque and unchanged, an old authenticated
    // contract's empty/nonempty status may be preserved only with its metadata.
    // Require explicit opening to check zero metadata canonically.
    let (class_key) = key(p+32);
    if (class_key.residue != 0) {
        return (domain=op);
    }
    if (class_key.low != 0) {
        return (domain=op);
    }
    let (nonce_key) = key(p+64);
    if (nonce_key.residue != 0) {
        return (domain=op);
    }
    if (nonce_key.low != 0) {
        return (domain=op);
    }
    if (child == 0) {
        assert 1 = 0;
    }
    if (child == 255) {
        assert 1 = 0;
    }
    return (domain=op);
}

func forest{range_check_ptr,bitwise_ptr: BitwiseBuiltin*,tape: felt*, leaf: Leaf*, front: Frontier*}(
    end: felt*
) -> (root: felt*) {
    alloc_locals;
    assert_nn_le(68,end-tape);
    assert tape[0] = 0;
    assert tape[1] = 0;
    assert tape[2] = 0;
    assert tape[3] = 64;
    local payload: felt* = tape+4;
    let tape = tape+68;
    let (local zero) = zeros();

    let (local heads) = get_label_location(label_value=global_rows);
    let (local root) = span_digest(SUITE,heads+6*58,58,payload-4,68);
    let (z) = zero_pos();
    walk(Env(kind=2,owner=zero,owner_key=Key(residue=0,low=0),heads=heads),z,6,payload,end);
    let (local classes) = get_label_location(label_value=class_rows);
    let (z) = zero_pos();
    walk(Env(kind=3,owner=zero,owner_key=Key(residue=0,low=0),heads=classes),z,6,payload+32,end);
    return (root=root);
}

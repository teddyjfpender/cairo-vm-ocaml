from pstc.bounds import assert_nn_le
from starkware.cairo.common.registers import get_label_location
from pstc.proof_packet import increasing
from starkware.cairo.common.math import unsigned_div_rem

// For fixed 32-byte strings these two residues are injective: the field prime
// is odd and 256*p exceeds 2^256. Each byte is checked by its enclosing hash.
struct Key {
    residue: felt,
    low: felt,
}
struct Leaf {
    kind: felt,
    owner: Key,
    key: Key,
    data: felt*,
}
struct Frontier {
    kind: felt,
    owner: Key,
    depth: felt,
    path: Key,
    parent: felt,
    digest: felt*,
}
struct Env {
    kind: felt,
    owner: felt*,
    owner_key: Key,
    heads: felt*,
}
struct Pos {
    depth: felt,
    path: Key,
}
func zero_key() -> (k: Key) {
    return (k=Key(residue=0, low=0));
}
func zero_pos() -> (p: Pos) {
    let (z) = zero_key();
    return (p=Pos(depth=0, path=z));
}

func key(a: felt*) -> (k: Key) {
    // Generated body uses the ordinary base-256 expansion.
    return (k=Key(residue=KEY_EXPR, low=a[31]));
}
func eq32(a: felt*, b: felt*) {
    EQ32
    return ();
}
func zeros32(a: felt*) {
    ZERO32
    return ();
}
func nonzero32(a: felt*) {
    if (a[31] != 0) {
        return ();
    }
    if (a[0] != 0) {
        return ();
    }
    let (k) = key(a);
    if (k.residue != 0) {
        return ();
    }
    if (k.low != 0) {
        return ();
    }
    assert 1 = 0;
    return ();
}
func felt32{range_check_ptr}(a: felt*) {
    let (prime) = get_label_location(label_value=field_prime);
    return increasing(a, prime, 32);
}
func eq_key(a: Key,b: Key) -> (yes: felt) {
    if (a.residue != b.residue) {
        return (yes=0);
    }
    if (a.low != b.low) {
        return (yes=0);
    }
    return (yes=1);
}
func digit{range_check_ptr}(p: Pos, base: felt, value: felt, bits: felt) -> (q: Pos) {
    let (_, low) = unsigned_div_rem(p.path.low * base + value, 256);
    return (q=Pos(depth=p.depth+bits, path=Key(residue=p.path.residue*base+value, low=low)));
}
func append{range_check_ptr}(path: Pos, bytes: felt*, full: felt, rem: felt) -> (q: Pos) {
    if (full == 31) {
        let next = Pos(depth=path.depth+248, path=Key(residue=path.path.residue*2**248 + EXPR31, low=bytes[30]));
        return append(next,bytes+31,0,rem);
    }
    if (full == 30) {
        let next = Pos(depth=path.depth+240, path=Key(residue=path.path.residue*2**240 + EXPR30, low=bytes[29]));
        return append(next,bytes+30,0,rem);
    }
    if (full == 32) {
        let (k) = key(bytes);
        // A full 256-bit edge can only start at depth zero.
        assert path.depth = 0;
        return (q=Pos(depth=256,path=k));
    }
    if (full != 0) {
        let x = bytes[0];
        let next = Pos(depth=path.depth+8, path=Key(residue=path.path.residue*256+x, low=x));
        return append(next, bytes+1, full-1, rem);
    }
    if (rem == 0) {
        return (q=path);
    }
    tempvar powers: felt* = new (1,2,4,8,16,32,64,128,256);
    let base = powers[rem];
    tempvar v = bytes[0] / powers[8-rem];
    assert_nn_le(v, base-1);
    return digit(path,base,v,rem);
}

func field_prime() {
    dw 8;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 17;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 0;
    dw 1;
    ret;
}

from types import Key, Leaf, Frontier, key, eq_key, eq32, felt32, zeros32
from pstc.bounds import assert_nn_le

struct Write {
    tag: felt,
    owner: Key,
    key: Key,
    data: felt*,
}
func parse{range_check_ptr}(body: felt*,remaining: felt,w: Write*) {
    alloc_locals;
    if (remaining == 0) {
        return ();
    }
    let (local owner) = key(body+1);
    let (local k) = key(body+33);
    felt32(body+65);
    if (body[0] == 1) {
        assert w[0] = Write(tag=1,owner=owner,key=k,data=body);
    } else {
        assert body[0] = 2;
        // Deletion of an entire contract is outside this variant.
        let (v) = key(body+65);
        if (k.residue == 0) {
            if (k.low == 0) {
                if (v.residue == 0) {
                    if (v.low == 0) {
                        assert 1 = 0;
                    }
                }
            }
        }
        assert w[0] = Write(tag=2,owner=Key(residue=0,low=0),key=owner,data=body);
    }
    return parse(body+97,remaining-1,w+Write.SIZE);
}

func frontiers(a: Frontier*,b: Frontier*,end: Frontier*) {
    if (a == end) {
        return ();
    }
    assert a.kind = b.kind;
    assert a.owner = b.owner;
    assert a.depth = b.depth;
    assert a.path = b.path;
    eq32(a.digest,b.digest);
    if (b.parent == 2) {
        assert a.parent = 2;
    }
    if (b.parent == 1) {
        if (a.parent != 2) {
            assert a.parent = 1;
        }
    }
    return frontiers(a+Frontier.SIZE,b+Frontier.SIZE,end);
}
func storage_owner(w: Write*,end: Write*,owner: Key) {
    if (w == end) {
        assert 1 = 0;
        return ();
    }
    if (w.tag == 1) {
        let (found) = eq_key(w.owner,owner);
        if (found == 1) {
            return ();
        }
    }
    return storage_owner(w+Write.SIZE,end,owner);
}

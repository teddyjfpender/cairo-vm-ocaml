from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from class_binding import Declared
from starkware.cairo.common.registers import get_label_location
from starkware.cairo.common.memcpy import memcpy
from pq_base.byte_ops import read_be
from span import span_digest
from prefixes import class_rows
from suite import SUITE
from types import Key, Leaf, Frontier, key, eq_key, eq32, felt32, zeros32
from pstc.bounds import assert_nn_le

struct Write {
    tag: felt,
    owner: Key,
    key: Key,
    data: felt*,
}
func parse{range_check_ptr,bitwise_ptr: BitwiseBuiltin*}(body: felt*,end: felt*,remaining: felt,w: Write*,classes: felt,records: Declared*) {
    alloc_locals;
    if (remaining == 0) {
        assert classes = 0;
        assert body = end;
        return ();
    }
    assert_nn_le(33,end-body);
    if (body[0] == 3) {
        assert_nn_le(1,classes);
        assert_nn_le(37,end-body);
        let (local srcn) = read_be(body+33,4,0);
        assert_nn_le(1,srcn);
        assert_nn_le(srcn,524288);
        assert_nn_le(41+srcn,end-body);
        local exec_len: felt* = body+37+srcn;
        let (local exn) = read_be(exec_len,4,0);
        assert_nn_le(1,exn);
        assert_nn_le(exn,524288);
        assert_nn_le(41+srcn+exn,end-body);
        let (local heads) = get_label_location(label_value=class_rows);
        let (local src) = span_digest(SUITE,heads+7*58,58,body+33,4+srcn);
        let (local exe) = span_digest(SUITE,heads+8*58,58,exec_len,4+exn);
        let (local data) = alloc();
        memcpy(data+33,src,32);
        memcpy(data+65,exe,32);
        let (k) = key(body+1);
        assert records[2-classes] = Declared(key=body+1,source=body+37,source_size=srcn,executable=exec_len+4,executable_size=exn);
        assert w[0] = Write(tag=3,owner=Key(residue=0,low=0),key=k,data=data);
        return parse(exec_len+4+exn,end,remaining-1,w+Write.SIZE,classes-1,records);
    }
    assert_nn_le(97,end-body);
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
    return parse(body+97,end,remaining-1,w+Write.SIZE,classes,records);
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

from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.math import assert_lt_felt
from pstc.bounds import assert_nn_le
from types import Key, Leaf, eq32, zeros32
from relation import Write, storage_owner

struct ID {
    kind: felt,
    owner: Key,
    key: Key,
}
struct Tables {
    old: Leaf*,
    new_: Leaf*,
    w: Write*,
    no: felt,
    nn: felt,
    nw: felt,
    used_old: felt*,
    used_new: felt*,
    used_w: felt*,
}
struct Counts {
    records: felt,
    old: felt,
    new_: felt,
    writes: felt,
}

func after{range_check_ptr}(a: ID,b: ID) {
    if (a.kind != b.kind) {
        return assert_lt_felt(a.kind,b.kind);
    }
    if (a.owner.residue != b.owner.residue) {
        return assert_lt_felt(a.owner.residue,b.owner.residue);
    }
    if (a.owner.low != b.owner.low) {
        return assert_lt_felt(a.owner.low,b.owner.low);
    }
    if (a.key.residue != b.key.residue) {
        return assert_lt_felt(a.key.residue,b.key.residue);
    }
    return assert_lt_felt(a.key.low,b.key.low);
}

func leaf_at{range_check_ptr}(base: Leaf*,size: felt,idx: felt,used: felt*,serial: felt) -> (row: Leaf*, amount: felt) {
    if (idx == 255) {
        return (row=base,amount=0);
    }
    // For size zero the two range checks cannot sum to -1 in the field.
    assert_nn_le(idx,size-1);
    assert used[idx] = serial;
    return (row=base+idx*Leaf.SIZE,amount=1);
}
func writes{range_check_ptr}(t: Tables,id: ID,p: felt*,n: felt,serial: felt,min_index: felt,previous: Write*) -> (last: Write*) {
    if (n == 0) {
        return (last=previous);
    }
    let idx = p[0];
    assert_nn_le(idx,t.nw-1);
    assert_nn_le(min_index,idx);
    assert t.used_w[idx] = serial;
    let item = t.w+idx*Write.SIZE;
    assert item.tag = id.kind;
    assert item.owner = id.owner;
    assert item.key = id.key;
    return writes(t,id,p+1,n-1,serial+1,idx+1,item);
}
func matched(t: Tables,id: ID,old: Leaf*,had: felt,new_: Leaf*,present: felt,last: Write*,changed: felt) {
    if (present == 0) {
        assert had = 1;
        assert id.kind = 1;
        if (changed == 0) {
            assert 1 = 0;
        }
        return zeros32(last.data+65);
    }
    if (changed != 0) {
        if (id.kind == 1) {
            return eq32(new_.data+32,last.data+65);
        }
        if (id.kind == 3) {
            assert had = 0;
            assert changed = 1;
        }
        eq32(new_.data+32,last.data+33);
        return eq32(new_.data+64,last.data+65);
    }
    if (had == 1) {
        eq32(old.data+32,new_.data+32);
        if (id.kind == 1) {
            return ();
        }
        return eq32(old.data+64,new_.data+64);
    }
    assert id.kind = 2;
    storage_owner(t.w,t.w+t.nw*Write.SIZE,id.key);
    zeros32(new_.data+32);
    return zeros32(new_.data+64);
}

// The index arrays are uninitialized write-once destinations. A duplicate
// index in distinct rows would assign different serials to the same cell.
// Bounds and final counts turn the injections into exhaustive permutations.
func rows{range_check_ptr}(t: Tables,p: felt*,end: felt*,last_id: ID,c: Counts) {
    alloc_locals;
    if (p == end) {
        assert t.no = c.old;
        assert t.nn = c.new_;
        assert t.nw = c.writes;
        return ();
    }
    assert_nn_le(3,end-p);
    local n = p[2];
    assert_nn_le(n,t.nw);
    assert_nn_le(n+3,end-p);
    let (local old,local had) = leaf_at(t.old,t.no,p[0],t.used_old,c.records);
    let (local new_,local present) = leaf_at(t.new_,t.nn,p[1],t.used_new,c.records);
    local id: ID;
    if (had == 1) {
        assert id = ID(kind=old.kind,owner=old.owner,key=old.key);
    } else {
        assert present = 1;
    }
    if (present == 1) {
        assert id = ID(kind=new_.kind,owner=new_.owner,key=new_.key);
    }
    if (c.records != 0) {
        after(last_id,id);
        tempvar range_check_ptr = range_check_ptr;
    } else {
        tempvar range_check_ptr = range_check_ptr;
    }
    let (last) = writes(t,id,p+3,n,c.writes,0,t.w);
    matched(t,id,old,had,new_,present,last,n);
    return rows(t,p+3+n,end,id,Counts(records=c.records+1,old=c.old+had,new_=c.new_+present,writes=c.writes+n));
}
func join{range_check_ptr}(old: Leaf*,no: felt,new_: Leaf*,nn: felt,w: Write*,nw: felt,p: felt*,end: felt*) {
    alloc_locals;
    let (local a) = alloc();
    let (local b) = alloc();
    let (local d) = alloc();
    let id = ID(kind=0,owner=Key(residue=0,low=0),key=Key(residue=0,low=0));
    let counts = Counts(records=0,old=0,new_=0,writes=0);
    return rows(Tables(old=old,new_=new_,w=w,no=no,nn=nn,nw=nw,used_old=a,used_new=b,used_w=d),p,end,id,counts);
}

%builtins output
from starkware.cairo.common.alloc import alloc
from starkware.starknet.core.os.profiled.environment import Node, Record, Tree
from pq_os.nodes import find, created_record

func template() -> (p: felt*) {
    tempvar p: felt* = new (
        11, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 19, 9,
    );
    return (p=p);
}

func row(r: Record*, kind: felt, owner: felt*, digest: felt*) {
    assert r[0] = Record(candidate=256 * kind + digest[0], kind=kind, owner=owner,
                         node=Node(domain=1, payload=owner, size=0, digest=digest));
    return ();
}

func main{output_ptr: felt*}() {
    alloc_locals;
    let (local bytes) = template();
    let (mem) = alloc();
    local records: Record* = cast(mem, Record*);
    // Both overlapping 32-byte windows start with zero, differ only at the last byte.
    local a: felt* = bytes + 1;
    local b: felt* = bytes + 2;
    row(records, 2, a, a);
    row(records + Record.SIZE, 2, b, b);
    row(records + 2 * Record.SIZE, 1, a, b);
    row(records + 3 * Record.SIZE, 2, a, b);
    row(records + 4 * Record.SIZE, 2, a, b);
    local tree: Tree = Tree(algorithm=1, width=32, kind=2, owner=a, source=records,
                            count=5, created=records, limit=5);
    let (first, found) = find(records, 5, tree, b);
    assert found = 1;
    assert first = records + 3 * Record.SIZE;
    let (last, found) = created_record(records, records + 5 * Record.SIZE, tree, b);
    assert found = 1;
    assert last = records + 4 * Record.SIZE;
    let (_, found) = find(records, 3, tree, b);
    assert found = 0;
    let (_, found) = created_record(records, records + 3 * Record.SIZE, tree, b);
    assert found = 0;
    let (_, found) = find(records, 0, tree, b);
    assert found = 0;
    let (_, found) = created_record(records, records, tree, b);
    assert found = 0;
    return ();
}

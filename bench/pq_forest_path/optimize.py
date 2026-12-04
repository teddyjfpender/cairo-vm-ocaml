"""Lower fixed byte operations to the separately checked PQ path runner."""
import re


def implicits(s, names):
    for name in names.split():
        pat=r"func "+name+r"(\{([^}]*)\})?(?=\()"
        def extend(m):
            existing=m.group(2)
            return "func "+name+"{"+(existing+"," if existing else "")+"pq_path_ops_ptr: felt*}"
        s,n=re.subn(pat,extend,s)
        assert n==1,name
    return s


def apply(d):
    p=d/"entry.cairo";s=p.read_text().replace("%builtins output range_check PROFILE","%builtins output range_check PROFILE pq_path_ops")
    p.write_text(implicits(s,"execute main"))
    p=d/"types.cairo";s=p.read_text();a=s.index("func key(");b=s.index("func zeros32",a)
    s=s[:a]+'''func packed{pq_path_ops_ptr: felt*}(a: felt*, bits: felt, n: felt) -> (k: Key) {
    assert pq_path_ops_ptr[0] = 0;
    assert pq_path_ops_ptr[1] = cast(a,felt);
    assert pq_path_ops_ptr[2] = bits;
    assert pq_path_ops_ptr[3] = n;
    let k = Key(residue=pq_path_ops_ptr[4],low=pq_path_ops_ptr[5]);
    let pq_path_ops_ptr = pq_path_ops_ptr+9;
    return (k=k);
}
func key(a: felt*) -> (k: Key) {
    return packed(a,256,32);
}
func eq32(a: felt*, b: felt*) {
    assert pq_path_ops_ptr[0] = 1;
    assert pq_path_ops_ptr[1] = cast(a,felt);
    assert pq_path_ops_ptr[2] = cast(b,felt);
    assert pq_path_ops_ptr[3] = 32;
    assert pq_path_ops_ptr[4] = 1;
    let pq_path_ops_ptr = pq_path_ops_ptr+9;
    return ();
}
'''+s[b:]
    a=s.index("func append{");b=s.index("func field_prime",a)
    s=s[:a]+'''func append{range_check_ptr,pq_path_ops_ptr: felt*}(path: Pos, bytes: felt*, n: felt, bits: felt) -> (q: Pos) {
    alloc_locals;
    let (local k) = packed(bytes,bits,n);
    let (powers) = get_label_location(label_value=path_powers);
    if (n == 1) {
        let (q) = digit(path,powers[bits],k.residue,bits);
        return (q=q);
    }
    return (q=Pos(depth=path.depth+bits,path=Key(residue=path.path.residue*powers[bits]+k.residue,low=k.low)));
}
func path_powers() {
'''+''.join(f"    dw 2**{i};\n" for i in range(257))+'    ret;\n}\n'+s[b:]
    p.write_text(implicits(s,'key eq32 nonzero32'))
    p=d/'relation.cairo';s=p.read_text().replace('assert w[0] = Write(tag=1,owner=owner,key=k,data=body);','assert w[0] = Write(tag=1,owner=owner,key=k,data=body);\n        return parse(body+97,remaining-1,w+Write.SIZE);');s=s.replace('if (a == end) {','alloc_locals;\n    if (a == end) {').replace('eq32(a.digest,b.digest);','eq32(a.digest,b.digest);\n    local further: felt* = pq_path_ops_ptr;').replace('return frontiers(a+','let pq_path_ops_ptr = further;\n    return frontiers(a+');p.write_text(implicits(s,'parse frontiers'))
    p=d/'join.cairo';s=p.read_text().replace("return zeros32(last.data+65);","zeros32(last.data+65);\n        return ();").replace("return zeros32(new_.data+64);","zeros32(new_.data+64);\n    return ();");p.write_text(implicits(s,'matched rows join'))
    p=d/'walk.cairo';s=p.read_text();a=s.index('        let (local full,local rem)');b=s.index('        walk(env,next',a)
    s=s[:a]+'''        let (next) = append(pos,p+4,n-36,bits);
'''+s[b:];p.write_text(implicits(s,'walk forest'))

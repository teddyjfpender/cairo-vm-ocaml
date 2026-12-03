"""Generate a fixed-suite declaration join with exact equality of the two source byte strings."""
from envelope import replace_once, sha3


def prepare(product, out, name):
    entry = (product / "declarations.cairo").read_text()
    entry = replace_once(entry, "%builtins output range_check bitwise keccak",
                         f"%builtins output range_check bitwise keccak {name}")
    entry = replace_once(entry, "keccak_ptr: KeccakBuiltin*}() {", f"keccak_ptr: KeccakBuiltin*, {name}_ptr: felt*}}() {{")
    entry = replace_once(entry, "from pq_os.hash import hash", "from pq_os.hash import hash\nfrom pq_os.bytes import validate")
    entry = replace_once(entry, "    let (local payload_id) = payload_hash(payload, size);",
                         f"""    validate(payload, 72);
    let (local payload_id) = payload_hash(payload, size);
    local keccak_bitwise: BitwiseBuiltin* = bitwise_ptr;
    let bitwise_ptr = cast({name}_ptr, BitwiseBuiltin*);""")
    entry = replace_once(entry, "    local bitwise_ptr: BitwiseBuiltin* = bitwise_ptr;",
                         f"    local {name}_ptr: felt* = cast(bitwise_ptr, felt*);\n    let bitwise_ptr = keccak_bitwise;")
    checks = (product / "cairo/pq_os/declared_rows.cairo").read_text()
    checks = replace_once(checks, "from pq_os.hash import hash",
                          "from pq_os.hash import hash\nfrom span import span_digest\nfrom pq_os.bytes import validate")
    checks = replace_once(checks, "    copy(data, frame + 29, size);\n    return hash(descriptor[7], frame, 29 + size, 29 + 1024 * 1024);",
                          "    assert_nn_le(size, 1024 * 1024);\n    local range_check_ptr = range_check_ptr;\n    let (out) = span_digest(descriptor[7], frame, 29, data, size);\n    return (out=out);")
    checks = replace_once(checks, "    assert_nn_le(385, size);",
                          "    assert_nn_le(385, size);\n    validate(p, 385);")
    checks = replace_once(checks, "    assert_nn_le(10, end - p);",
                          "    assert_nn_le(10, end - p);\n    validate(p, 4);")
    checks = replace_once(checks, "    assert tag = 0x505649440001;\n    return records",
                          "    assert tag = 0x505649440001;\n    validate(p + 4, size);\n    return records")
    source = "    equal(full.source, tx + 375, n);"
    checks = replace_once(checks, source, """    let (local blocks, local tail) = unsigned_div_rem(n, 32);
    equal_blocks(full.source, tx + 375, blocks);
    equal(full.source + blocks * 32, tx + 375 + blocks * 32, tail);""")
    direct = "\n".join(f"    assert a[{i}] = b[{i}];" for i in range(32))
    checks = replace_once(checks, "func declaration{", f"""func equal_blocks(a: felt*, b: felt*, blocks: felt) {{
    if (blocks == 0) {{
        return ();
    }}
{direct}
    return equal_blocks(a + 32, b + 32, blocks - 1);
}}

func declaration{{""")
    (out / "pq_os/declared_rows.cairo").write_text(checks)
    (out / "pq_os/envelope_sha3.cairo").write_text(sha3((product / "cairo/pq_os/envelope_sha3.cairo").read_text()))
    return entry

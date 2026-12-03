"""Specialize full Keccak rate packing and exact Sierra equality to the byte-ops execution layout."""
from envelope import replace_once


def add_implicit(text, function, name="pq_byte_ops_ptr"):
    start = text.index("func " + function + "{")
    end = text.index("}", start)
    return text[:end] + f", {name}: felt*" + text[end:]


def prepare(out, entry, *, equality):
    builtins, body = entry.split("\n", 1)
    entry = builtins + " pq_byte_ops\n" + add_implicit(body, "main")
    if equality:
        add_equality(out)
    path = out / "pq_os/envelope_sha3.cairo"
    sha = path.read_text()
    for fun in ("full_blocks", "payload_state", "payload_hash"):
        sha = add_implicit(sha, fun)
    start = sha.index("    absorb_cell(data,")
    end = sha.index("    assert inputs[5]", start)
    setup = """    assert pq_byte_ops_ptr[0] = 0;
    assert pq_byte_ops_ptr[1] = cast(data, felt);
    assert pq_byte_ops_ptr[2] = 0;
    assert pq_byte_ops_ptr[3] = 104;
"""
    for i in range(5):
        setup += f"    assert bitwise_ptr.x = state[{i}];\n"
        setup += f"    assert bitwise_ptr.y = pq_byte_ops_ptr[{4+i}];\n"
        setup += f"    assert inputs[{i}] = bitwise_ptr.x_xor_y;\n"
        setup += "    let bitwise_ptr = bitwise_ptr + BitwiseBuiltin.SIZE;\n"
    sha = sha[:start] + setup + "    let pq_byte_ops_ptr = pq_byte_ops_ptr + 9;\n" + sha[end:]
    for line in ("return absorb(first, size + 16, initial);",
                 "return absorb(bytes + 88 + blocks * 104, tail, state);"):
        sha = replace_once(sha, line, line.replace("return absorb", "let (out) = absorb") + "\n    return (out=out);")
    path.write_text(sha)
    return entry


def add_equality(out):
    path = out / "pq_os/declared_rows.cairo"
    checks = path.read_text()
    for fun in ("records", "declaration"):
        checks = add_implicit(checks, fun)
    checks = replace_once(checks, """    let (local blocks, local tail) = unsigned_div_rem(n, 32);
    equal_blocks(full.source, tx + 375, blocks);
    equal(full.source + blocks * 32, tx + 375 + blocks * 32, tail);""", """    assert pq_byte_ops_ptr[0] = 1;
    assert pq_byte_ops_ptr[1] = cast(full.source, felt);
    assert pq_byte_ops_ptr[2] = cast(tx + 375, felt);
    assert pq_byte_ops_ptr[3] = n;
    assert pq_byte_ops_ptr[4] = 1;
    let pq_byte_ops_ptr = pq_byte_ops_ptr + 9;""")
    path.write_text(checks)

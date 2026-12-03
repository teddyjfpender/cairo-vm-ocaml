"""Specialize the checked byte-span transaction program's outer SHA3 pass."""


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise ValueError("unexpected transaction source around " + old)
    return source.replace(old, new)


def entry(source):
    # The authenticated Declare instance consumes exactly the remaining source
    # cells, checks each is a byte, and compares the digest to the signed ID.
    for required in ("assert size = 385 + source_len;",
                     "span_digest(descriptor[7], artifact, 29, tx + 375, source_len)",
                     "equal(source_id, tx + 229, 32);", "assert available = 0;"):
        if source.count(required) != 1:
            raise ValueError("unexpected Declare byte coverage around " + required)
    changes = (
        ("from pq_os.envelope_sha3 import payload_hash",
         "from pq_os.envelope_sha3 import payload_hash\nfrom pq_os.bytes import validate"),
        ("        let (local source_len)", "        validate(record, 385);\n        let (local source_len)"),
        ("    assert_nn_le(315, size);", "    validate(record, size);\n    assert_nn_le(315, size);"),
        ("    assert_nn_le(4, available);", "    assert_nn_le(4, available);\n    validate(data, 4);"),
        ("    let (magic) = read_be(input, 6, 0);",
         "    validate(input, 72);\n    let (magic) = read_be(input, 6, 0);"),
    )
    for old, new in changes:
        source = replace_once(source, old, new)
    return source


def sha3(source):
    source = replace_once(source, "    validate(bytes, size);",
                          "    // The transaction parser and checked source span bound all bytes.")
    start = source.index("func pack5(")
    end = source.index("func absorb_cell", start)
    rows = ["func pack25(bytes: felt*) -> (value: felt) {", "    tempvar word_24 = bytes[24];"]
    for i in reversed(range(24)):
        rows.append(f"    tempvar word_{i} = word_{i+1} * 256 + bytes[{i}];")
    return source[:start] + "\n".join(rows + ["    return (value=word_0);", "}", "", ""]) + source[end:]

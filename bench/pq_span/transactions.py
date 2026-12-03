"""Compile the original signed-payload checker with independent hash and SHA3 cursors."""


def entry(source, name):
    text = source.replace("%builtins output range_check bitwise keccak",
                          f"%builtins output range_check bitwise keccak {name}\nfrom span import span_digest")
    start = text.index("func main{")
    args = text.index("}() {", start)
    text = text[:args] + f", {name}_ptr: felt*" + text[args:]
    copy = "memcpy(artifact + 29, tx + 375, source_len);"
    digest = "hash(descriptor[7], artifact, 29 + source_len, 8 * 1024 * 1024)"
    assert text.count(copy) == text.count(digest) == 1
    text = text.replace(copy, "assert_nn_le(29 + source_len, 8 * 1024 * 1024);")
    text = text.replace(digest, "span_digest(descriptor[7], artifact, 29, tx + 375, source_len)")
    # Only the outer SHA3-384 envelope uses the actual bitwise segment.
    switch = "    let (local initial) = hash("
    restore = "    let (local payload) = payload_hash("
    assert text.count(switch) == text.count(restore) == 1
    text = text.replace(switch, "    local sha3_bitwise: BitwiseBuiltin* = bitwise_ptr;\n"
                        f"    let bitwise_ptr = cast({name}_ptr, BitwiseBuiltin*);\n" + switch)
    text = text.replace(restore, f"    local {name}_ptr: felt* = cast(bitwise_ptr, felt*);\n"
                        "    let bitwise_ptr = sha3_bitwise;\n" + restore)
    return text

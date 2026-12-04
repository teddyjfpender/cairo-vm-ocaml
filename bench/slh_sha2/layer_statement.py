"""Emit a fixed Cairo statement for layer zero of the SHA2-128s devnet run.

Use fixture.exe VECTORS records | python layer_statement.py VECTORS > layer.cairo.
Compile with --cairo_path bench/slh_sha2. Expected endpoints use hashlib.
"""
import hashlib
import struct
import sys
from pathlib import Path

vectors = Path(sys.argv[1])
seed = (vectors / "run.pub.der").read_bytes()[-32:-16]
signature = (vectors / "run.sig.bin").read_bytes()
assert len(signature) == 7856
digits = []
first = None
for line in sys.stdin:
    if line.startswith("chain "):
        _, layer, index, digit = line.split()
        if int(layer):
            break
        assert int(index) == len(digits)
        digits.append(int(digit))
    elif first is None:
        first = bytes.fromhex(line)
assert len(digits) == 35 and first is not None
address = bytearray(first[:22])
state = struct.unpack(">8I", first[64:96])
def literal(words):
    return "cast(new (" + ", ".join(map(str, words)) + "), felt*)"

print("""%builtins range_check bitwise
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.cairo_sha256.sha256_utils import finalize_sha256
from wots_relation import chain
func main{range_check_ptr, bitwise_ptr: BitwiseBuiltin*}() {
    alloc_locals;
    let (local start) = alloc();
    let cursor = start;""")
print("    local state: felt* =", literal(state) + ";")
for index, digit in enumerate(digits):
    assert 0 <= digit <= 15
    offset = 16 * (1 + 14 * 13 + index)
    node = signature[offset:offset + 16]
    address[14:18] = index.to_bytes(4, "big")
    address[18:22] = bytes(4)
    print("    tempvar addr =", literal(struct.unpack(">5I", address[:20])) + ";")
    print("    tempvar node =", literal(struct.unpack(">4I", node)) + ";")
    print(f"    let (local cursor{index}, endpoint) = chain(cursor, state, node, addr, {digit});")
    for step in range(digit, 15):
        address[18:22] = step.to_bytes(4, "big")
        node = hashlib.sha256(seed + bytes(48) + address + node).digest()[:16]
    for i, word in enumerate(struct.unpack(">4I", node)):
        print(f"    assert endpoint[{i}] = {word};")
    print(f"    let cursor = cursor{index};")
print("    finalize_sha256(start, cursor);\n    return ();\n}")

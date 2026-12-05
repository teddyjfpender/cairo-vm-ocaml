"""Emit a fixed Cairo statement for layer zero of the SHA2-128s devnet run.

Use python layer_statement.py VECTORS > layer.cairo.
Compile with --cairo_path bench/slh_sha2. Expected endpoints use hashlib.
"""
import hashlib
import struct
import sys
from pathlib import Path

vectors = Path(sys.argv[1])
pk = (vectors / "run.pub.der").read_bytes()[-32:]
seed = pk[:16]
signature = (vectors / "run.sig.bin").read_bytes()
assert len(signature) == 7856
# Independently recover the first WOTS message from the signature's FORS paths.
message = (vectors / "run.msg.bin").read_bytes()
r = signature[:16]
def sha(data):
    return hashlib.sha256(data).digest()

digest = sha(r + seed + sha(r + pk + bytes(2) + message) + bytes(4))
tree = int.from_bytes(digest[20:28], "big") & ((1 << 54) - 1)
leaf = int.from_bytes(digest[28:30], "big") & 511
fors_calls = []
def fors_hash(kind, height, index, body, side=None):
    addr = struct.pack(">BQBIII", 0, tree, kind, leaf, height, index)
    fors_calls.append((kind, height, addr + body, side))
    return sha(seed + bytes(48) + addr + body)[:16]

roots = []
for i in range(14):
    index = i * 4096 + ((int.from_bytes(digest[12*i//8:12*i//8+2], "big")
                          >> (4 if i % 2 == 0 else 0)) & 4095)
    pos = 16 * (1 + 13 * i)
    node = fors_hash(3, 0, index, signature[pos:pos+16])
    for height in range(1, 13):
        pos += 16
        sibling = signature[pos:pos+16]
        pair = sibling + node if index % 2 else node + sibling
        side = index % 2
        index //= 2
        node = fors_hash(3, height, index, pair, side)
    roots.append(node)
layer_message = int.from_bytes(fors_hash(4, 0, 0, b"".join(roots)), "big")
digits = [int(c, 16) for c in f"{layer_message:032x}"]
checksum = sum(15 - d for d in digits)
digits.extend(int(c, 16) for c in f"{checksum:03x}")
address = bytearray(struct.pack(">BQBIII", 0, tree, 0, leaf, 0, 0))

# Emit a verifier-owned compression table for the external proof benchmark.
# Include the seed initialization row, then reconstruct each address, starting
# node and endpoint from the signed fixture independently of the OxCairo trace.
if sys.argv[2:] in (["--records"], ["--statement"], ["--records-all"], ["--statement-all"]):
    statement_only = sys.argv[2].startswith("--statement")
    layers = 7 if sys.argv[2].endswith("-all") else 1
    from starkware.cairo.common.cairo_sha256.sha256_utils import (
        IV, compute_message_schedule, sha2_compress_function,
    )
    prefix = seed + bytes(48)
    state = sha2_compress_function(IV, compute_message_schedule(struct.unpack(">16I", prefix)))
    midstate = struct.pack(">8I", *state)
    print((prefix + struct.pack(">8I", *IV) + midstate).hex())
    inner = r + pk + bytes(2) + message
    for body in (inner, r + seed + sha(inner) + bytes(4)):
        padded = body + bytes([128]) + bytes((-len(body)-9) % 64) + (len(body)*8).to_bytes(8, "big")
        assert len(padded) == 128
        chaining = IV
        for pos in (0, 64):
            block = padded[pos:pos+64]
            before = struct.pack(">8I", *chaining)
            chaining = sha2_compress_function(chaining, compute_message_schedule(struct.unpack(">16I", block)))
            after = struct.pack(">8I", *chaining)
            print((block + (bytes(32) if statement_only and pos else before)
                   + (bytes(32) if statement_only and not pos else after)).hex())
        assert after == sha(body)
    for kind, height, body, side in fors_calls:
        padded = body + bytes([128]) + bytes((-len(body)-9) % 64) + ((64+len(body))*8).to_bytes(8, "big")
        chaining = state
        for pos in range(0, len(padded), 64):
            block = padded[pos:pos+64]
            input_state = struct.pack(">8I", *chaining)
            chaining = sha2_compress_function(chaining, compute_message_schedule(struct.unpack(">16I", block)))
            output_state = struct.pack(">8I", *chaining)
            if statement_only and side is not None:
                start = 22 + 16 * side
                block = block[:start] + bytes(16) + block[start+16:]
            if statement_only and pos:
                input_state = bytes(32)
            if statement_only and (pos+64 < len(padded) or (kind == 3 and height < 12)):
                output_state = bytes(32)
            print((block + input_state + output_state).hex())
        assert struct.pack(">8I", *chaining) == sha(prefix + body)
    for layer in range(layers):
        ends = []
        for index, digit in enumerate(digits):
            offset = 16 * (1 + 14 * 13 + layer * 44 + index)
            node = signature[offset:offset + 16]
            for step in range(digit, 15):
                addr = struct.pack(">BQBIII", layer, tree, 0, leaf, index, step)
                body = addr + node
                digest = sha(prefix + body)
                block = body + bytes([128]) + bytes(17) + (816).to_bytes(8, "big")
                public_block = block
                public_output = digest
                if statement_only:
                    if step != digit:
                        public_block = block[:22] + bytes(16) + block[38:]
                    if step != 14:
                        public_output = bytes(32)
                print((public_block + midstate + public_output).hex())
                node = digest[:16]
            ends.append(node)
        # Compress all 35 endpoints into the WOTS public key, then follow
        # the nine authenticated siblings to obtain the next layer message.
        addr = struct.pack(">BQBIII", layer, tree, 1, leaf, 0, 0)
        body = addr + b"".join(ends)
        padded = body + bytes([128]) + bytes((-len(body)-9) % 64) + ((64+len(body))*8).to_bytes(8, "big")
        chaining = state
        for pos in range(0, len(padded), 64):
            block = padded[pos:pos+64]
            input_state = struct.pack(">8I", *chaining)
            chaining = sha2_compress_function(chaining, compute_message_schedule(struct.unpack(">16I", block)))
            output_state = struct.pack(">8I", *chaining)
            public_state = bytes(32) if statement_only and pos else input_state
            print((block + public_state + (bytes(32) if statement_only else output_state)).hex())
        node = sha(prefix + body)[:16]
        assert output_state[:16] == node
        for height in range(1, 10):
            offset = 16 * (1 + 14 * 13 + layer * 44 + 35 + height - 1)
            sibling = signature[offset:offset + 16]
            pair = sibling + node if leaf & 1 else node + sibling
            right_child = leaf & 1
            leaf //= 2
            addr = struct.pack(">BQBIII", layer, tree, 2, 0, height, leaf)
            digest = sha(prefix + addr + pair)
            body = addr + pair
            block = body + bytes([128, 0]) + (944).to_bytes(8, "big")
            output = digest
            if statement_only:
                start = 22 + 16 * right_child
                block = block[:start] + bytes(16) + block[start+16:]
                if height < 9:
                    output = bytes(32)
            print((block + midstate + output).hex())
            node = digest[:16]
        digits = [int(c, 16) for c in node.hex()]
        checksum = sum(15 - d for d in digits)
        digits.extend(int(c, 16) for c in f"{checksum:03x}")
        leaf = tree & 511
        tree >>= 9
    if layers == 7 and node != pk[16:]:
        raise ValueError("hypertree root does not match fixture public key")
    sys.exit(0)

def literal(words):
    return "cast(new (" + ", ".join(map(str, words)) + "), felt*)"

if sys.argv[2:] == ["--builtin-layer"]:
    print("""%builtins output range_check pq_wots_chain pq_slh_thash
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.memcpy import memcpy
from wots_relation import nibbles

func main{output_ptr: felt*, range_check_ptr, pq_wots_chain_ptr: felt*, pq_slh_thash_ptr: felt*}() {
    alloc_locals;
    let (local starts) = alloc();
    let (local endpoints) = alloc();""")
    print(f"    local seed: felt* = {literal(seed)};")
    print(f"    let (checksum) = nibbles({layer_message}, starts + 32, 32, 0);")
    print("    nibbles(checksum, starts + 35, 3, 0);")
    ends = bytearray()
    for index, digit in enumerate(digits):
        offset = 16 * (1 + 14 * 13 + index)
        node = signature[offset:offset+16]
        address = bytearray(struct.pack(">BQBIII", 0, tree, 0, leaf, index, 0))
        print("    assert [pq_wots_chain_ptr] = cast(seed, felt);")
        print(f"    assert [pq_wots_chain_ptr + 1] = cast({literal(address)}, felt);")
        print(f"    assert [pq_wots_chain_ptr + 2] = cast({literal(node)}, felt);")
        print(f"    assert [pq_wots_chain_ptr + 3] = starts[{index}];")
        for byte in range(16):
            print(f"    assert endpoints[{16*index+byte}] = [pq_wots_chain_ptr + {4+byte}];")
        print("    let pq_wots_chain_ptr = pq_wots_chain_ptr + 20;")
        for step in range(digit, 15):
            address[21] = step
            node = sha(seed + bytes(48) + address + node)[:16]
        ends.extend(node)
    address = struct.pack(">BQBIII", 0, tree, 1, leaf, 0, 0)
    print("    assert [pq_slh_thash_ptr] = cast(seed, felt);")
    print(f"    assert [pq_slh_thash_ptr + 1] = cast({literal(address)}, felt);")
    print("    assert [pq_slh_thash_ptr + 2] = cast(endpoints, felt);")
    print("    assert [pq_slh_thash_ptr + 3] = 35;")
    for index, byte in enumerate(sha(seed + bytes(48) + address + ends)[:16]):
        print(f"    assert [pq_slh_thash_ptr + {4+index}] = {byte};")
    print("""    memcpy(output_ptr, pq_slh_thash_ptr + 4, 16);
    let output_ptr = output_ptr + 16;
    let pq_slh_thash_ptr = pq_slh_thash_ptr + 20;
    return ();
}""")
    sys.exit(0)

print("""%builtins range_check bitwise
from starkware.cairo.common.alloc import alloc
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin
from starkware.cairo.common.cairo_sha256.sha256_utils import finalize_sha256
from wots_relation import chain, nibbles
func main{range_check_ptr, bitwise_ptr: BitwiseBuiltin*}() {
    alloc_locals;
    let (local start) = alloc();
    let (local starts) = alloc();
    let cursor = start + 32;""")
iv = (0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19)
for i, word in enumerate((*struct.unpack(">16I", seed + bytes(48)), *iv)):
    print(f"    assert start[{i}] = {word};")
print("""    %{
        from starkware.cairo.common.cairo_sha256.sha256_utils import compute_message_schedule, sha2_compress_function
        segments.write_arg(ids.start + 24, sha2_compress_function(memory.get_range(ids.start + 16, 8), compute_message_schedule(memory.get_range(ids.start, 16))))
    %}
    let state = start + 24;""")
print(f"    let (checksum) = nibbles({layer_message}, starts + 32, 32, 0);")
print("    nibbles(checksum, starts + 35, 3, 0);")
for index, digit in enumerate(digits):
    assert 0 <= digit <= 15
    offset = 16 * (1 + 14 * 13 + index)
    node = signature[offset:offset + 16]
    address[14:18] = index.to_bytes(4, "big")
    address[18:22] = bytes(4)
    print("    tempvar addr =", literal(struct.unpack(">5I", address[:20])) + ";")
    print("    tempvar node =", literal(struct.unpack(">4I", node)) + ";")
    print(f"    let (local cursor{index}, endpoint) = chain(cursor, state, node, addr, starts[{index}]);")
    for step in range(digit, 15):
        address[18:22] = step.to_bytes(4, "big")
        node = hashlib.sha256(seed + bytes(48) + address + node).digest()[:16]
    for i, word in enumerate(struct.unpack(">4I", node)):
        print(f"    assert endpoint[{i}] = {word};")
    print(f"    let cursor = cursor{index};")
print("    finalize_sha256(start, cursor);\n    return ();\n}")

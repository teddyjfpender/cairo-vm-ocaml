"""Emit a Cairo check for the complete FORS and hypertree of a fixed SHA2-128s fixture."""
import hashlib
import struct
import sys
from pathlib import Path

folder = Path(sys.argv[1])
pk = (folder / "run.pub.der").read_bytes()[-32:]
message = (folder / "run.msg.bin").read_bytes()
signature = (folder / "run.sig.bin").read_bytes()
if (len(pk), len(message), len(signature)) != (32, 32, 7856):
    raise ValueError("expected SHA2-128s wallet fixture")
seed, root = pk[:16], pk[16:]
r = signature[:16]
def sha(data):
    return hashlib.sha256(data).digest()

def buf(data):
    return "cast(new (" + ", ".join(map(str, data)) + "), felt*)"

digest = sha(r + seed + sha(r + pk + bytes(2) + message) + bytes(4))
tree = int.from_bytes(digest[20:28], "big") & ((1 << 54) - 1)
leaf = int.from_bytes(digest[28:30], "big") & 511
def address(layer, kind, keypair, height, index):
    return struct.pack(">BQBIII", layer, tree, kind, keypair, height, index)

def path(node, siblings, index, layer, kind, keypair):
    for height, start in enumerate(range(0, len(siblings), 16), 1):
        sibling = buf(siblings[start:start + 16])
        left, right = (sibling, node) if index & 1 else (node, sibling)
        index //= 2
        addr = buf(address(layer, kind, keypair, height, index))
        print(f"    let (node) = parent(seed, {addr}, {left}, {right});")
        node = "node"
    return node

print("""%builtins output range_check pq_wots_chain pq_slh_thash
from starkware.cairo.common.alloc import alloc
from checked_tree import copy_node, parent, tweak, wots_pk

func main{output_ptr: felt*, range_check_ptr, pq_wots_chain_ptr: felt*, pq_slh_thash_ptr: felt*}() {
    alloc_locals;
    let (local roots) = alloc();""")
print(f"    local seed: felt* = {buf(seed)};")
pos = 16
for i in range(14):
    bits = int.from_bytes(digest[12*i//8:12*i//8+2], "big")
    index = 4096*i + ((bits >> (4 if i % 2 == 0 else 0)) & 4095)
    secret = buf(signature[pos:pos+16])
    addr = buf(address(0, 3, leaf, 0, index))
    print(f"    let (node) = tweak(seed, {addr}, {secret}, 1);")
    pos += 16
    path("node", signature[pos:pos+192], index, 0, 3, leaf)
    pos += 192
    print(f"    copy_node(roots + {16*i}, node);")
print(f"    let (node) = tweak(seed, {buf(address(0, 4, leaf, 0, 0))}, roots, 14);")
for layer in range(7):
    addresses = buf(b"".join(address(layer, 0, leaf, chain, 0) for chain in range(35)))
    nodes = buf(signature[pos:pos+560])
    pk_address = buf(address(layer, 1, leaf, 0, 0))
    print(f"    let (node) = wots_pk(seed, {addresses}, {nodes}, node, {pk_address});")
    pos += 560
    path("node", signature[pos:pos+144], leaf, layer, 2, 0)
    pos += 144
    leaf, tree = tree & 511, tree >> 9
assert pos == len(signature)
for i, byte in enumerate(root):
    print(f"    assert node[{i}] = {byte};")
print("""    copy_node(output_ptr, node);
    let output_ptr = output_ptr + 16;
    return ();
}""")

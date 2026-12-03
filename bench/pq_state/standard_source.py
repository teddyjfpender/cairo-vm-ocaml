"""Emit an ordinary Starknet class-hash fixture from the same Sierra artifact used by PVID.
Run under the pinned cairo-compile Python environment.
"""

import argparse
import json
from pathlib import Path
from Crypto.Hash import keccak
from starkware.cairo.common.poseidon_hash import poseidon_hash_many as h

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()
source = args.source
c = json.loads(source.read_bytes())
data = list(map(lambda w: int(w, 0), c["sierra_program"]))
v = int.from_bytes(b"CONTRACT_CLASS_V0.1.0", "big")
tables = c["entry_points_by_type"]
if tables["EXTERNAL"] or tables["L1_HANDLER"] or len(tables["CONSTRUCTOR"]) != 1:
    raise ValueError("expected the single-constructor map benchmark fixture")
ep = tables["CONSTRUCTOR"][0]
selector = int(ep["selector"], 0)
fn = ep["function_idx"]
abi = (
    int.from_bytes(keccak.new(digest_bits=256, data=c["abi"].encode()).digest(), "big")
    % 2**250
)
expected = h([v, h([]), h([]), h([selector, fn]), abi, h(data)]) % (2**251 - 256)
print(
    "source bytes",
    source.stat().st_size,
    "sierra felts",
    len(data),
    "expected",
    hex(expected),
)

s = (
    """%builtins output range_check poseidon
from starkware.cairo.common.cairo_builtins import PoseidonBuiltin
from starkware.cairo.common.registers import get_label_location
from starkware.starknet.core.os.contract_class.contract_class import ContractClass, ContractEntryPoint, CONTRACT_CLASS_VERSION, class_hash

func input_words() {
"""
    + "".join(f"    dw {w};\n" for w in [selector, fn] + data)
    + """}
func main{output_ptr: felt*, range_check_ptr, poseidon_ptr: PoseidonBuiltin*}() {
    let (base) = get_label_location(label_value=input_words);
    tempvar ep = cast(base, ContractEntryPoint*);
    tempvar cls = new ContractClass(CONTRACT_CLASS_VERSION, 0, ep, 0, ep, 1, ep, ABI, SIZE, base + 2);
    let digest = class_hash(cls);
    assert output_ptr[0] = digest;
    let output_ptr = output_ptr + 1;
    return ();
}
""".replace("ABI", str(abi)).replace("SIZE", str(len(data)))
)
args.output.write_text(s)

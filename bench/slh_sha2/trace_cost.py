"""Attribute a cairo-run relocated binary trace to compiler instruction scopes."""
import argparse
import collections
import json
import struct
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("program", type=Path)
parser.add_argument("trace", type=Path)
args = parser.parse_args()
program = json.loads(args.program.read_bytes())
locations = program["debug_info"]["instruction_locations"]
# cairo-run relocates segment zero (program) to address one.
scopes = {1 + int(pc): info["accessible_scopes"][-1] for pc, info in locations.items()}
counts = collections.Counter(scopes[pc] for _, _, pc in struct.iter_unpack("<3Q", args.trace.read_bytes()))
total = sum(counts.values())
for scope, count in counts.most_common():
    print(f"{count:8d} {100 * count / total:6.2f}% {scope}")

"""Convert fixture.exe VECTORS records output to packed_records.cairo program input."""
import argparse
import json
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("layer", type=int, choices=range(7))
parser.add_argument("grouping", choices=("chain", "layer"))
args = parser.parse_args()
chains = []
selected = False
for line in sys.stdin:
    if line.startswith("chain "):
        _, layer, index, digit = line.split()
        selected = int(layer) == args.layer
        if selected:
            if int(index) != len(chains) or not 0 <= int(digit) <= 15:
                raise ValueError("invalid chain descriptor")
            chains.append((15 - int(digit), []))
    elif selected:
        record = bytes.fromhex(line)
        if len(record) != 128:
            raise ValueError("invalid record length")
        chains[-1][1].append([int.from_bytes(record[i:i+4], "big") for i in range(0, 128, 4)])
if len(chains) != 35 or any(n != len(rows) for n, rows in chains):
    raise ValueError("incomplete layer")
groups = [rows for _, rows in chains if rows]
if args.grouping == "layer":
    groups = [[row for group in groups for row in group]]
json.dump({"groups": groups}, sys.stdout)

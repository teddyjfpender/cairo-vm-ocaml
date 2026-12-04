"""Encode a SHA2-128s reference statement's nonzero compression outputs."""
import argparse
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("statement", type=Path)
parser.add_argument("output", type=Path)
args = parser.parse_args()
rows = args.statement.read_text().splitlines()
if not 324 <= len(rows) <= 324 + 7 * 35 * 15:
    parser.error("unexpected SHA2-128s statement row count")
encoded = bytearray(len(rows).to_bytes(2, "big"))
for index, line in enumerate(rows):
    record = bytes.fromhex(line)
    if len(record) != 128:
        parser.error(f"invalid record size at row {index}")
    digest = record[96:]
    if any(digest):
        encoded.extend(index.to_bytes(2, "big"))
        encoded.extend(digest)
args.output.write_bytes(encoded)

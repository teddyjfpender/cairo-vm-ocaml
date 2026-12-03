"""Recover four pinned input records from the existing signed declaration state witness."""
import hashlib
import json
import struct
import sys
import zipfile
from pathlib import Path


def extract(path):
    here = Path(__file__).resolve().parent
    expected = json.loads((here/"class-messages.json").read_text())
    with zipfile.ZipFile(here.parent/"pq_declaration_forest/declarations.zip") as archive:
        witness = archive.read("blake2s.input")
    if hashlib.sha256(witness).hexdigest() != expected["state_sha256"]:
        raise ValueError("state fixture fingerprint mismatch")
    with path.open("wb") as output:
        for record in expected["messages"]:
            left = bytes.fromhex(record["left_hex"])
            offset,n = record["right_offset"],record["right_length"]
            right = witness[offset:offset+n]
            pin = bytes.fromhex(record["expected_blake2s"])
            if len(right) != n or hashlib.blake2s(left+right).digest() != pin:
                raise ValueError("class digest mismatch")
            for part in (left,right):
                output.write(struct.pack(">I", len(part))+part)
            output.write(pin)


if __name__ == "__main__":
    extract(Path(sys.argv[1]))

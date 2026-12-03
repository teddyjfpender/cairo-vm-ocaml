"""Compare the 55 logical claims, PC counts and separately pinned statement on the real Declare."""
import argparse
from collections import Counter
import hashlib
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def claims(wire):
    records = []
    offset = 0
    while offset < len(wire):
        left = offset
        inputs = []
        for _ in range(2):
            size = int.from_bytes(wire[offset:offset+4], "big")
            offset += 4
            inputs.append(wire[offset:offset+size])
            offset += size
        expected = hashlib.blake2s(b"".join(inputs)).digest()
        if wire[offset:offset+32] != expected:
            raise ValueError("logical digest mismatch")
        offset += 32
        records.append(wire[left:offset])
    return records


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("runner","data","original"):
        parser.add_argument(arg,type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        records = {}
        for label,source,enabled in [("original",args.original,False),("scalar",args.data,False),
                                     ("batch",args.data,True)]:
            prefix = root / label
            out = subprocess.check_output([
                args.runner,source/"blake2s-full/program.json",args.data/"blake2s.forest",
                args.data/"blake2s.output","100000",prefix.with_suffix(".pcs"),
                prefix.with_suffix(".words"),prefix.with_suffix(".spans")],
                env=dict(os.environ,OXC_PQ_AUDIT_SCALAR="0" if enabled else "1"),text=True)
            if f"blake2s_batches={int(enabled)}" not in out:
                raise ValueError(out)
            records[label] = claims(prefix.with_suffix(".spans").read_bytes())
        if len(records["batch"]) != 55 or Counter(records["original"]) != Counter(records["batch"]):
            raise ValueError("class linkage changed the scalar claim multiset")
        if records["scalar"] != records["batch"]:
            raise ValueError("batch changed the ordered claims")
        if (root/"batch.pcs").read_bytes() != (root/"scalar.pcs").read_bytes():
            raise ValueError("batch changed the executed PCs")
        print("55 digest claims validated; equal scalar/SIMD PCs and ordered spans, equal original multiset")


if __name__ == "__main__":
    main()

"""Cross-check every recorded VM digest using hashlib or the BLAKE3 Python package."""
import argparse
import hashlib
from pathlib import Path


def check(path, digest):
    instances = 0
    raw_bytes = 0
    with path.open("rb") as f:
        while header := f.read(4):
            if len(header) != 4:
                raise ValueError("incomplete first length")
            h = digest()
            for i in range(2):
                n = int.from_bytes(header, "big")
                if n > 16 << 20:
                    raise ValueError("span length exceeds VM limit")
                data = f.read(n)
                if len(data) != n:
                    raise ValueError("incomplete input")
                h.update(data)
                raw_bytes += n
                if i == 0:
                    header = f.read(4)
                    if len(header) != 4:
                        raise ValueError("missing second length")
            if f.read(32) != h.digest():
                raise ValueError(f"digest mismatch at instance {instances}")
            instances += 1
    print(f"{instances} valid digests over {raw_bytes} bytes")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("suite", choices=["blake2s", "blake3"])
    cli.add_argument("records", type=Path)
    args = cli.parse_args()
    if args.suite == "blake3":
        from blake3 import blake3
        check(args.records, blake3)
    else:
        check(args.records, hashlib.blake2s)

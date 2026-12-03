"""Verify every Cairo-returned PSTC empty digest against its independently framed preimage."""
import argparse
import hashlib
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=["blake2s", "blake3"])
    parser.add_argument("runner", type=Path)
    parser.add_argument("program", type=Path)
    args = parser.parse_args()
    algorithm = 1 if args.suite == "blake3" else 2
    hash_bytes = hashlib.blake2s
    if algorithm == 1:
        from blake3 import blake3
        hash_bytes = blake3

    descriptor = bytes.fromhex("505354430001") + algorithm.to_bytes(2, "big") + bytes.fromhex("002001000001")
    wire = bytearray()
    for kind in (2, 3):
        for height in range(257):
            framed = (b"PSTC/H/v1\0" + descriptor + bytes([0, kind]) + bytes(32)
                      + (2).to_bytes(4, "big") + height.to_bytes(2, "big"))
            wire.extend(hash_bytes(framed).digest())

    cmd = [str(args.runner), "--layout", "starknet_with_keccak", "--print_output"]
    output = subprocess.check_output([*cmd, str(args.program)], text=True)
    lines = output.splitlines()
    if not lines or lines[0].strip() != "Program Output:":
        raise ValueError("missing Cairo output header")
    actual = bytes(int(line) for line in lines[1:] if line.strip())
    if actual != wire:
        raise ValueError("Cairo empty digests differ from reference")
    for entry in ("bad_suite", "bad_kind", "bad_height"):
        proc = subprocess.run([*cmd, "--entrypoint", entry, str(args.program)], capture_output=True, text=True)
        if proc.returncode != 1 or not ("ASSERT_EQ" in proc.stderr or "Range-check" in proc.stderr):
            raise ValueError(f"{entry} did not fail in Cairo: {proc.stderr}")
    print(f"{args.suite}: 514 direct lookups, 16,448 digest bytes, and three invalid arguments checked")


if __name__ == "__main__":
    main()

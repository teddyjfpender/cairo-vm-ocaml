"""Tamper with each kind of exported field and demand independent rejection."""
from pathlib import Path
import argparse
from check_trace import check


def main(suite, witness, public, wire):
    rates, pairs = check(suite, witness, public, wire)
    if rates < 2:
        raise ValueError("requires a witness with consecutive full rates")
    rate_size = 1 + 4 + 8 + 104 + 5 * 32
    # Skip the ten-byte header. Check the second rate's offset, data and result.
    at = 10 + rate_size
    offsets = [0, at, at+4, at+12, at+13, at+117]
    if pairs:
        # Equality's first actual input pointer is serialized after tag and length.
        offsets.extend([10 + rates * rate_size + 12, len(wire)-1])
    corruptions = [wire[:x] + bytes([wire[x] ^ 1]) + wire[x+1:] for x in offsets]
    for malformed in corruptions + [wire[:-1], wire+b"\x00"]:
        try:
            check(suite, witness, public, malformed)
        except ValueError:
            continue
        raise AssertionError("accepted a forged operation record")
    print(f"rejected {len(corruptions)+2} altered transcripts")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("suite", choices=["blake2s", "blake3"])
    for name in ("witness", "public", "wire"):
        cli.add_argument(name, type=Path)
    args = cli.parse_args()
    main(args.suite, args.witness.read_bytes(), args.public.read_bytes(), args.wire.read_bytes())

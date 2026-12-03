"""Build and check a private state witness from a node-exported inventory and ordered writes."""

import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

from encode import encode


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=("blake2s", "blake3"))
    for name in ("capture", "checker", "program", "audit_input", "statement", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("program_pin")
    parser.add_argument("--max-steps", type=int, default=1_000_000)
    args = parser.parse_args()
    with args.statement.open("rb") as stream:
        statement = stream.read(111)
    if len(statement) != 110:
        parser.error("expected exactly 110 public bytes")
    # Capture is untrusted. The independent Cairo checker receives the original
    # statement and the caller-selected program identity as separate arguments.
    with TemporaryDirectory(dir=args.output.parent) as directory:
        stage = Path(directory)
        public = stage / "expected"
        public.write_bytes(statement)
        preimages = subprocess.check_output(
            [args.capture.resolve(), args.suite, args.audit_input, public]
        )
        witness = encode(preimages, statement)
        if len(witness) > 65536:
            parser.error("private witness exceeds the 64 KiB verifier limit")
        private = stage / "witness"
        private.write_bytes(witness)
        subprocess.run(
            [args.checker.resolve(), "--forest", args.program, args.program_pin,
             private, public, str(args.max_steps)],
            check=True,
        )
        private.replace(args.output)


if __name__ == "__main__":
    main()

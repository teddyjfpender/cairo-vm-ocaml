"""Exercise sender admission on a directory extracted from funded-transfers.zip."""

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path


def check(suite, receipt, args, directory):
    source = args.extracted / suite
    script = Path(__file__).with_name("from_replay.py")
    output = directory / "published"
    output.write_bytes(b"preserve")
    other = "blake2s" if suite == "blake3" else "blake3"
    fields = {"parent": 14, "updates": 46, "new": 78}
    cases = ["suite", *fields, "inventory", "expected_length", "pin", "budget"]
    for case in ["valid", *cases]:
        inventory = bytearray((source / "audit-input").read_bytes())
        expected = bytearray((source / "expected").read_bytes())
        if case == "inventory":
            inventory[-1] ^= 1
        if case in fields:
            expected[fields[case]] ^= 1
        if case == "expected_length":
            expected += b"!"
        (directory / "audit").write_bytes(inventory)
        (directory / "expected").write_bytes(expected)
        command = [
            sys.executable, script, other if case == "suite" else suite, args.capture,
            args.checkers / f"oxcairo-pq-state-{suite}",
            args.programs / f"{suite}-new.packed", directory / "audit",
            directory / "expected", output,
            "00" * 32 if case == "pin" else receipt["forest"]["program_sha256"],
            "--max-steps", "1" if case == "budget" else "1000000",
        ]
        result = subprocess.run(command, capture_output=True)
        if case == "valid":
            result.check_returncode()
            if len(output.read_bytes()) != receipt["private_bytes"]:
                raise RuntimeError(f"unexpected {suite} witness size")
            output.write_bytes(b"preserve")
            continue
        if result.returncode == 0 or output.read_bytes() != b"preserve":
            raise RuntimeError(f"sender accepted or published {suite} {case}")
    print(f"{suite}: {len(cases)} sender negatives passed; previous output preserved")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("extracted", "capture", "checkers", "programs"):
        cli.add_argument(name, type=Path)
    args = cli.parse_args()
    receipts = json.loads(Path(__file__).with_name("funded-transfers.json").read_text())
    for suite, receipt in receipts.items():
        with tempfile.TemporaryDirectory() as tmp:
            check(suite, receipt, args, Path(tmp))

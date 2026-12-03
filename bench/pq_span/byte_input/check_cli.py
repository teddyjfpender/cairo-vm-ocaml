"""Exercise both installed state checkers and the trust boundaries of their CLI."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


def run(cmd, error=None):
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if error is not None:
        if proc.returncode == 0 or error not in proc.stderr:
            raise AssertionError((cmd, proc.returncode, proc.stderr))
        return
    proc.check_returncode()
    return json.loads(proc.stdout)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("bin", type=Path)
    cli.add_argument("replay", type=Path)
    cli.add_argument("perseverance", type=Path)
    args = cli.parse_args()
    fixtures = args.perseverance / "domains/execution/pq-snos/fixtures"
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        for suite, other in (("blake2s", "blake3"), ("blake3", "blake2s")):
            exe = args.bin / f"oxcairo-pq-state-{suite}"
            packed = directory / f"{suite}.packed"
            subprocess.run([args.bin/"cairo-vm-ocaml", args.replay/f"{suite}-state/program.json",
                            "--pack_program", packed], check=True)
            artifact = packed.read_bytes()
            pin = hashlib.sha256(artifact).hexdigest()
            witness = fixtures/f"transfer-{suite}.input"
            expected = fixtures/f"transfer-{suite}.output"
            foreign = fixtures/f"transfer-{other}.output"
            cmd = [exe, packed, pin, witness, expected, "2000000"]
            report = run(cmd)
            assert report["program_sha256"] == pin and report["public_bytes"] == 110
            run(cmd[:-1]+["1"], "step limit exhausted")
            run(cmd[:4]+[foreign, cmd[-1]], "fixed suite")
            run([args.bin/f"oxcairo-pq-state-{other}", packed, pin, witness, foreign, cmd[-1]], "builtins")
            damaged = directory/"expected"
            data = bytearray(expected.read_bytes())
            data[-1] ^= 1
            damaged.write_bytes(data)
            run(cmd[:4]+[damaged, cmd[-1]], "statement mismatch")
            run(cmd[:3]+[fixtures/f"transfer-{other}.input"]+cmd[4:], "ASSERT_EQ")
            packed.write_bytes(artifact[:-1])
            run(cmd, "SHA-256 mismatch")
            print(suite, report["steps"], "steps; all six negative controls passed")


if __name__ == "__main__":
    main()

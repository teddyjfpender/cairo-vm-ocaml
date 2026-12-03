"""Exercise both installed state checkers and the trust boundaries of their CLI."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import zipfile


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
    cli.add_argument("--forest", type=Path, help="directory containing both compiled forest suite overlays")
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

            if args.forest:
                proof_dir = args.perseverance / "tests/interop/external-proving/pstc-span-transcript"
                forest_program = directory / f"{suite}-forest.packed"
                subprocess.run([args.bin / "cairo-vm-ocaml", args.forest / suite / "program.json",
                                "--pack_program", forest_program], check=True)
                forest_pin = hashlib.sha256(forest_program.read_bytes()).hexdigest()
                with zipfile.ZipFile(proof_dir / "forest-fixtures.zip") as archive:
                    for case in ("transfer", "deletion"):
                        private = directory / "forest.input"
                        statement = directory / "forest.output"
                        private.write_bytes(archive.read(f"{case}-{suite}.forest"))
                        statement.write_bytes(archive.read(f"{case}-{suite}.output"))
                        command = [exe, "--forest", forest_program, forest_pin, private, statement, "100000"]
                        checked = run(command)
                        assert checked["program_sha256"] == forest_pin and checked["witness_format"] == "forest"
                        assert checked["public_bytes"] == 110
                        run(command[:1] + command[2:], "builtins")
                        run([args.bin / f"oxcairo-pq-state-{other}"] + command[1:], "fixed suite")
                        run(command[:-1] + ["100"], "step limit exhausted")
                        private.write_bytes(bytes(65537))
                        run(command, "input too large")
                        print(suite, case, checked["steps"], "forest steps")


if __name__ == "__main__":
    main()

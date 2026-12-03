"""Compare the scalar and bulk hint on all eight integrated native workloads."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def run(vm, program, data, expected, scalar):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder)
        env = dict(os.environ, OXCAIRO_AUDIT_SCALAR_INPUT=str(int(scalar)), OXCAIRO_AUDIT_ARTIFACTS=folder)
        subprocess.run([vm, program, data, expected, "200000000", path / "pc-counts", path / "compressions",
                        path / "spans"], env=env, capture_output=True, check=True)
        digests = {}
        for f in sorted(path.iterdir()):
            with f.open("rb") as stream:
                digests[f.name] = hashlib.file_digest(stream, "sha256").hexdigest()
        return digests


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("vm", type=Path)
    cli.add_argument("replay", type=Path, help="output of integrated/replay.py")
    cli.add_argument("perseverance", type=Path)
    args = cli.parse_args()
    cases = {}
    for suite in ("blake2s", "blake3"):
        for name, case in (("source", "source"), ("tx", "transactions"), ("declare", "state"), ("transfer", "state")):
            if name == "transfer":
                prefix = args.perseverance / "domains/execution/pq-snos/fixtures" / f"transfer-{suite}"
            else:
                prefix = args.replay / f"{suite}-{name}"
            inputs = (args.vm, args.replay / f"{suite}-{case}/program.json",
                      prefix.with_suffix(".input"), prefix.with_suffix(".output"))
            scalar = run(*inputs, True)
            bulk = run(*inputs, False)
            if scalar != bulk:
                raise ValueError(f"{suite} {name} execution artifacts differ")
            cases[f"{suite}-{name}"] = bulk
    print(json.dumps(cases, indent=2))


if __name__ == "__main__":
    main()

"""Compare individual and joint fourfold-extension proofs of the same signed inputs."""
import argparse
import json
from pathlib import Path
import re
from statistics import median
import subprocess
import tempfile


def command(executable, mode, proof, fixtures):
    args = [executable, mode + "-rounds-4x", proof]
    for fixture in fixtures:
        statement = "statement" if mode == "prove" else "compact"
        args.extend(fixture / name for name in (statement, "run.pub.der", "run.msg.bin", "run.sig.bin"))
    return args


def milliseconds(report, field):
    match = re.search(rf"\b{field}=([\d.]+)(ns|µs|ms|s)\b", report)
    if match is None:
        raise ValueError(f"missing {field} duration in {report!r}")
    return float(match[1]) * {"ns": 1e-6, "µs": 1e-3, "ms": 1, "s": 1000}[match[2]]


def measure(executable, proof, fixtures):
    records = b"".join((fixture / "records").read_bytes().rstrip(b"\n") + b"\n" for fixture in fixtures)
    built = subprocess.check_output(command(executable, "prove", proof, fixtures), input=records).decode()
    verified = subprocess.check_output(command(executable, "verify", proof, fixtures), text=True)
    return milliseconds(built, "rounds_prove"), milliseconds(verified, "total"), proof.stat().st_size


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("fixtures", nargs="+", type=Path)
    parser.add_argument("--rounds", type=int, default=3)
    args = parser.parse_args()
    fixtures = args.fixtures
    if args.rounds < 1 or len(fixtures) < 2:
        parser.error("supply at least two fixture directories and a positive round count")
    if len({(fixture / "run.msg.bin").read_bytes() for fixture in fixtures}) != len(fixtures):
        parser.error("use distinct signed digests for the order and duplication checks")

    exe = args.executable.resolve()
    cases = [[fixture] for fixture in fixtures] + [fixtures]
    samples = [[] for _ in cases]
    with tempfile.TemporaryDirectory() as scratch:
        paths = [Path(scratch) / str(i) for i in range(len(cases))]
        for iteration in range(args.rounds):
            for offset in range(len(cases)):
                i = (iteration + offset) % len(cases)
                samples[i].append(measure(exe, paths[i], cases[i]))
        for invalid in (fixtures[::-1], fixtures[:-1], fixtures[:-1] + fixtures[:1]):
            result = subprocess.run(command(exe, "verify", paths[-1], invalid), capture_output=True)
            if result.returncode == 0:
                raise RuntimeError("joint proof accepted a changed input list")

    for case, runs in zip(cases, samples):
        construction, verification, size = map(median, zip(*runs))
        print(json.dumps(dict(fixtures=[str(f) for f in case], prove_ms=construction,
                              verify_ms=verification, proof_bytes=size,
                              compact_bytes=sum((f / "compact").stat().st_size for f in case))))


if __name__ == "__main__":
    main()

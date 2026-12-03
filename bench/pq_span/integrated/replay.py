"""Recompile and compare all eight workloads from the two local source checkouts."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import zipfile


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("perseverance", type=Path)
    cli.add_argument("bindings", type=Path)
    cli.add_argument("output", type=Path, help="new work directory")
    cli.add_argument("--compiler", default="cairo-compile")
    cli.add_argument("--pairs", type=int, default=15)
    args = cli.parse_args()
    if args.pairs < 1:
        cli.error("--pairs must be positive")
    here = Path(__file__).resolve().parent
    repo = args.perseverance.resolve()
    cairo = repo / "protocol/cairo"
    product = cairo / "pq-os"
    bindings = args.bindings.resolve()
    fixtures = repo / "domains/execution/pq-snos/fixtures"
    ox = here.parents[2]
    program = ox / "_build/default/bench/pq_state/audit.exe"
    reference = json.loads((here / "validation.json").read_text())
    out = args.output.resolve()
    out.mkdir()
    imports = [bindings, product / "cairo", cairo / "starknet-os-program/src/cairo", cairo / "commitments/cairo"]
    for case, source in {"state": product / "main.cairo", "transactions": product / "transactions.cairo",
                         "source": ox / "bench/pq_state/source_identity.cairo"}.items():
        subprocess.run([args.compiler, source, "--cairo_path", ":".join(map(str, imports)),
                        "--output", out / f"software-{case}.json"], check=True)
    with zipfile.ZipFile(fixtures / "large-declaration.zip") as archive:
        for suite in ("blake2s", "blake3"):
            for case in ("state", "transactions", "source"):
                overlay = out / f"{suite}-{case}"
                cmd = [sys.executable, here.parent / "compile.py", suite, case, repo, bindings,
                       overlay, "--compiler", args.compiler]
                if case == "transactions":
                    cmd.append("--checked-envelope")
                subprocess.run(cmd, check=True)
            for workload, case, fixture in (("source", "source", "source"), ("tx", "transactions", "transaction"),
                                            ("declare", "state", "state"), ("transfer", "state", None)):
                name = f"{suite}-{workload}"
                pinned = reference[name]
                files = {}
                for ext, key in (("input", "input"), ("output", "expected")):
                    if fixture is None:
                        path = fixtures / f"transfer-{suite}.{ext}"
                    else:
                        path = out / f"{name}.{ext}"
                        path.write_bytes(archive.read(f"{suite}/{fixture}.{ext}"))
                    if hashlib.sha256(path.read_bytes()).hexdigest() != pinned["sha256"][key]:
                        raise ValueError(f"{name} {ext} differs from the pinned workload")
                    files[ext] = path
                result = subprocess.run([sys.executable, here.parent / "compare.py", program,
                                         out / f"software-{case}.json", out / f"{suite}-{case}/program.json",
                                         files["input"], files["output"], "--pairs", str(args.pairs)],
                                        check=True, text=True, capture_output=True)
                (out / f"{name}.json").write_text(result.stdout)
                receipt = json.loads(result.stdout)
                for mode, runs in receipt["runs"].items():
                    expected = pinned["runs"][mode][0]["steps"]
                    if any(run["steps"] != expected for run in runs):
                        raise ValueError(f"{name} {mode} differs from the pinned step count")
                print(name, receipt["median_paired_ratios"], flush=True)

    for suite, other in (("blake2s", "blake3"), ("blake3", "blake2s")):
        for case, workload in (("source", "source"), ("state", "declare"), ("transactions", "tx")):
            attempt = subprocess.run(
                [program, out / f"{suite}-{case}/program.json", out / f"{other}-{workload}.input",
                 out / f"{other}-{workload}.output", "200000000"],
                capture_output=True, text=True,
            )
            if attempt.returncode == 0 or "ASSERT_EQ" not in attempt.stderr:
                raise ValueError(f"{suite} {case} did not reject the opposite suite inside Cairo")


if __name__ == "__main__":
    main()

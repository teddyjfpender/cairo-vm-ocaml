"""Measure matched secure software and span runs with independently supplied public bytes."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import time


def measure(vm, program, data, expected):
    start = time.perf_counter_ns()
    r = subprocess.run([vm, program, data, expected, "200000000"],
                       check=True, capture_output=True, text=True)
    cold = (time.perf_counter_ns() - start) * 1e-9
    fields = dict(word.split("=", 1) for word in r.stdout.split())
    return {"vm_seconds": float(fields["elapsed_s"]), "cold_seconds": cold,
            "steps": int(fields["steps"]), "spans": int(fields["span_instances"]),
            "bytes_hashed_in_spans": int(fields["span_input_bytes"])}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("vm", "software", "experimental", "input", "expected"):
        cli.add_argument(name, type=Path)
    cli.add_argument("--experimental-vm", type=Path, help="compare a second runner on the experimental program")
    cli.add_argument("--pairs", type=int, default=15)
    args = cli.parse_args()
    if args.pairs < 1:
        cli.error("--pairs must be positive")
    runs = {name: [] for name in ("software", "experimental")}
    for i in range(args.pairs):
        for name in runs if i % 2 == 0 else reversed(runs):
            vm = (args.experimental_vm or args.vm) if name == "experimental" else args.vm
            runs[name].append(measure(vm, getattr(args, name), args.input, args.expected))
    ratios = {k: statistics.median(a[k] / b[k] for a, b in zip(runs["software"], runs["experimental"]))
              for k in ("vm_seconds", "cold_seconds", "steps")}
    print(json.dumps({"median_paired_ratios": ratios, "runs": runs}, indent=2))


if __name__ == "__main__":
    main()

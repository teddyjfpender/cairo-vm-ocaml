"""Measure both declaration stages together against specified original programs."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import time


def pair(vm, programs, files):
    start = time.perf_counter()
    steps = 0
    vm_seconds = 0.0
    for program, (data, expected) in zip(programs, files):
        result = subprocess.run([vm, program, data, expected, "200000000"],
                                text=True, capture_output=True, check=True)
        fields = dict(s.split("=", 1) for s in result.stdout.split())
        steps += int(fields["steps"])
        vm_seconds += float(fields["elapsed_s"])
    return {"steps": steps, "vm_seconds": vm_seconds, "process_seconds": time.perf_counter() - start}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for arg in ("vm", "original_tx", "original_state", "replay"):
        cli.add_argument(arg, type=Path)
    cli.add_argument("--pairs", default=15, type=int)
    args = cli.parse_args()
    if args.pairs <= 0:
        cli.error("--pairs must be positive")
    receipt = {}
    for suite in ("blake2s", "blake3"):
        files = [(args.replay / f"{suite}-{phase}.input", args.replay / f"{suite}-{phase}.output")
                 for phase in ("tx", "declare")]
        programs = {"original": [args.original_tx, args.original_state],
                    "current": [args.replay / f"{suite}-{name}/program.json" for name in ("transactions", "state")]}
        runs = {name: [] for name in programs}
        for i in range(args.pairs):
            for name in programs if i % 2 == 0 else reversed(programs):
                runs[name].append(pair(args.vm, programs[name], files))
        ratios = {k: statistics.median(a[k]/b[k] for a, b in zip(runs["original"], runs["current"]))
                  for k in ("steps","vm_seconds","process_seconds")}
        receipt[suite] = {"runs": runs, "median_paired_ratios": ratios}
    print(json.dumps(receipt, indent=2))


if __name__ == "__main__":
    main()

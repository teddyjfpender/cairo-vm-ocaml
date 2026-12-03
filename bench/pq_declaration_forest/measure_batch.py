"""Alternate 24 complete four-way orders, matching the public input and VM binary."""
import argparse
import itertools
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import time


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("data", "original", "sequential", "runner", "receipt"):
        cli.add_argument(name, type=Path)
    args = cli.parse_args()
    runs = {
        "sequential": (args.sequential / "blake2s/program.json", args.data / "blake2s.input", True),
        "original_forest": (args.original / "blake2s-full/program.json", args.data / "blake2s.forest", True),
        "batch_program_scalar": (args.data / "blake2s-full/program.json", args.data / "blake2s.forest", True),
        "batch_program_simd": (args.data / "blake2s-full/program.json", args.data / "blake2s.forest", False),
    }
    receipt = []
    for order in itertools.permutations(runs):
        row = {}
        for name in order:
            program, tape, scalar = runs[name]
            env = dict(os.environ, OXC_PQ_AUDIT_SCALAR="1" if scalar else "0")
            start = time.perf_counter_ns()
            raw = subprocess.check_output([args.runner, program, tape, args.data / "blake2s.output",
                                           "1000000"], env=env, text=True)
            duration = (time.perf_counter_ns() - start) / 1e6
            fields = dict(re.findall(r"(\w+)=([\w.]+)", raw))
            row[name] = {"vm_ms": 1000 * float(fields["elapsed_s"]), "process_ms": duration,
                         "steps": int(fields["steps"]), "batches": int(fields["blake2s_batches"])}
            if row[name]["batches"] != int(not scalar):
                raise ValueError(f"unexpected batch count: {raw}")
        receipt.append(row)
    args.receipt.write_text(json.dumps(receipt, indent=2)+"\n")
    for name in runs:
        print(name, *(statistics.median(r[name][k] for r in receipt)
                      for k in ("steps", "vm_ms", "process_ms")))
    for k in ("vm_ms", "process_ms"):
        ratios = [r["batch_program_scalar"][k] / r["batch_program_simd"][k] for r in receipt]
        print(k, "median paired ratio", statistics.median(ratios), "wins", sum(r > 1 for r in ratios))


if __name__ == "__main__":
    main()

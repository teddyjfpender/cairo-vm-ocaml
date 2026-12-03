"""Compare two compiled 256-compression Cairo programs under secure OxCairo."""
import argparse
import json
from pathlib import Path
import re
import statistics
import subprocess
import time


def measure(vm, program, layout):
    start = time.perf_counter_ns()
    run = subprocess.run([vm, program, "--layout", layout, "--print_output", "--stats",
                          "--secure_run", "true"], check=True, capture_output=True)
    elapsed = time.perf_counter_ns() - start
    steps = int(re.search(rb"\bsteps=(\d+)", run.stderr)[1])
    return run.stdout, steps, elapsed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("vm", "software", "builtin"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    samples = {"software": [], "builtin": []}
    steps = {}
    output = None
    for i in range(9):
        for name in (("software", "builtin") if i % 2 == 0 else ("builtin", "software")):
            layout = "all_cairo" if name == "software" else "perseverance_blake3"
            public, count, elapsed = measure(args.vm.resolve(), getattr(args, name), layout)
            if output is not None and public != output:
                raise ValueError("different public chaining values")
            output = public
            if steps.setdefault(name, count) != count:
                raise ValueError("step count changed across runs")
            samples[name].append(elapsed)
    medians = {name: statistics.median(times) / 1e6 for name, times in samples.items()}
    print(json.dumps({"compressions": 256, "steps": steps, "cold_median_ms": medians,
                      "cold_speedup": medians["software"] / medians["builtin"],
                      "step_reduction": steps["software"] / steps["builtin"],
                      "cold_samples_ns": samples, "public": output.decode().splitlines()}, indent=2))


if __name__ == "__main__":
    main()

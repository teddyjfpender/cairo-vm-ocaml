"""Compare the two consecutive declaration checks, including process launch time."""
import argparse
import json
import statistics
import subprocess
import time
from pathlib import Path


def stage(vm, program, inputs, expected):
    result = subprocess.run([vm, program, inputs, expected, "200000000"],
                            text=True, capture_output=True, check=True)
    fields = dict(pair.split("=", 1) for pair in result.stdout.split())
    return {"steps": int(fields["steps"]), "vm_seconds": float(fields["elapsed_s"])}


def main(a):
    samples = []
    for i in range(a.pairs):
        pair = {}
        for label in (("standard","checked") if i % 2 == 0 else ("checked","standard")):
            start = time.perf_counter()
            tx = stage(a.vm, getattr(a,label+"_tx"), a.payload, a.tx_expected)
            witness = a.checked_state_input if label == "checked" and a.checked_state_input else a.state
            state = stage(a.vm, getattr(a,label+"_state"), witness, a.state_expected)
            pair[label] = {"transactions":tx, "state":state, "wall_seconds":time.perf_counter()-start,
                           "vm_seconds":tx["vm_seconds"]+state["vm_seconds"],
                           "steps":tx["steps"]+state["steps"]}
        samples.append(pair)
    ratio = {k:statistics.median(p["standard"][k]/p["checked"][k] for p in samples)
             for k in ("steps","vm_seconds","wall_seconds")}
    print(json.dumps({"median_paired_ratios":ratio,"pairs":samples}, indent=2))


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ["vm","standard_tx","standard_state","checked_tx","checked_state",
                 "payload","state","tx_expected","state_expected"]:
        cli.add_argument(name,type=Path)
    cli.add_argument("--checked-state-input", type=Path, help="alternative private representation of the same state statement")
    cli.add_argument("--pairs",type=int,default=15)
    args = cli.parse_args()
    if args.pairs <= 0:
        cli.error("--pairs must be positive")
    main(args)

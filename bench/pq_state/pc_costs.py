"""Attribute executed program counters to their enclosing compiled Cairo functions."""
import argparse
from bisect import bisect_right
from collections import Counter
import json
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("counts", type=Path, help="PC_COUNTS output of the audit runner")
    args = parser.parse_args()
    program = json.loads(args.program.read_bytes())
    functions = sorted((meta["pc"], name) for name, meta in program["identifiers"].items()
                       if meta.get("type") == "function")
    starts = [pc for pc, _ in functions]
    costs = Counter()
    with args.counts.open() as f:
        for line in f:
            pc, steps = map(int, line.split())
            if not 0 <= pc < len(program["data"]) or steps < 0:
                raise ValueError("PC or instruction count outside program")
            i = bisect_right(starts, pc) - 1
            name = functions[i][1] if i >= 0 else "<compiler entry>"
            costs[name] += steps
    total = sum(costs.values())
    print(f"total {total}")
    for name, steps in costs.most_common(15):
        print(f"{steps:>10} {steps / total:>7.2%} {name}")


if __name__ == "__main__":
    main()

"""Measure three checks of the same independent statement with their own private representations."""
import argparse
from itertools import permutations
import json
from pathlib import Path
from statistics import median
import subprocess
from time import perf_counter_ns

from encode import encode


def measure(vm, program, private, public):
    start = perf_counter_ns()
    result = subprocess.run([vm, program, private, public, "100000000"],
                            check=True, text=True, capture_output=True)
    cold = (perf_counter_ns()-start)*1e-6
    fields = dict(term.split("=",1) for term in result.stdout.split())
    return {"steps":int(fields["steps"]), "vm_ms":float(fields["elapsed_s"])*1000,"process_ms":cold}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("vm","frozen","sequential","forest","out"): cli.add_argument(name,type=Path)
    cli.add_argument("--pairs",type=int,default=18)
    a=cli.parse_args()
    results={}
    for suite in ("blake2s","blake3"):
        for case in ("transfer","deletion"):
            name=f"{case}-{suite}";root=a.forest
            statement=root/f"{name}.output"
            original=root/f"{name}.input"; tape=root/f"{name}.forest"
            table=(root/f"{name}.projected").read_bytes();public=statement.read_bytes()
            inputs={"frozen":(a.frozen,original),"sequential":(a.sequential/suite/"program.json",original),
                    "forest":(root/suite/"program.json",tape)}
            orders=list(permutations(inputs))
            runs={k:[] for k in inputs};build=[]
            for i in range(a.pairs):
                for mode in orders[i%len(orders)]:
                    program,private=inputs[mode]
                    runs[mode].append(measure(a.vm,program,private,statement))
                start=perf_counter_ns();recreated=encode(table,public);build.append((perf_counter_ns()-start)*1e-6)
                assert recreated==tape.read_bytes()
            summary={k:{m:median(row[m] for row in r) for m in r[0]} for k,r in runs.items()}
            speedups={k:{m:median(x[m]/y[m] for x,y in zip(runs[k],runs["forest"]))
                        for m in runs[k][0]} for k in ("frozen","sequential")}
            results[name]={"summary":summary,"paired_speedups":speedups,"runs":runs,"producer_encode_ms":build,
                           "sizes":{"sequential_input_bytes":original.stat().st_size,"forest_tape_bytes":tape.stat().st_size,
                                    "projected_bytes":len(table),
                                    "program_bytes":{k:p.stat().st_size for k,(p,_) in inputs.items()}}}
            print(name,summary,speedups,"encode_ms",median(build),flush=True)
    a.out.write_text(json.dumps(results,indent=2)+"\n")


if __name__=="__main__":main()

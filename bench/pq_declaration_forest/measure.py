"""Interleave the current sequential VM and the class-binding forest on identical public statements."""
import argparse
import json
from pathlib import Path
import re
import statistics
import subprocess
import time

p=argparse.ArgumentParser(description=__doc__)
for n in ("data","sequential","runner","output"):p.add_argument(n,type=Path)
args=p.parse_args()
result={}
for suite in ("blake2s","blake3"):
    rows=[]
    for i in range(12):
        pair={}
        for mode in (("sequential","forest") if i%2==0 else ("forest","sequential")):
            program=(args.sequential/suite if mode=="sequential" else args.data/f"{suite}-full")/"program.json"
            witness=args.data/f"{suite}.{'input' if mode=='sequential' else 'forest'}"
            start=time.monotonic_ns()
            output=subprocess.check_output([args.runner,program,witness,args.data/f"{suite}.output","15000000","/dev/null"],text=True)
            wall=(time.monotonic_ns()-start)/1e6
            fields=dict(re.findall(r'(\w+)=([\w.]+)',output))
            pair[mode]={"steps":int(fields["steps"]),"vm_ms":1000*float(fields["elapsed_s"]),
                        "process_ms":wall,"spans":int(fields["span_instances"]),"hashed_bytes":int(fields["span_input_bytes"])}
        rows.append(pair)
    result[suite]=rows
    for k in ("steps","vm_ms","process_ms","spans","hashed_bytes"):
        print(suite,k,*[statistics.median(row[m][k] for row in rows) for m in ("sequential","forest")],flush=True)
args.output.write_text(json.dumps(result,indent=2)+"\n")

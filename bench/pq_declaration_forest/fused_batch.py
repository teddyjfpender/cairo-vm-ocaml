"""Check physical parity, then measure the sealed signed and compact declaration programs."""
import argparse
import hashlib
import itertools
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import time


def fingerprint(path):
    with path.open("rb") as stream:
        digest=hashlib.sha256()
        for block in iter(lambda:stream.read(1 << 20), b""):
            digest.update(block)
        return {"bytes":path.stat().st_size, "sha256":digest.hexdigest()}


def execute(runner, program, witness, expected, scalar, folder=None):
    env = dict(os.environ, OXC_PQ_AUDIT_SCALAR=str(int(scalar)))
    for name in ("OXCAIRO_AUDIT_ARTIFACTS","OXCAIRO_AUDIT_SHA3_SPANS","OXCAIRO_AUDIT_SCALAR_INPUT"):
        env.pop(name, None)
    command = [runner, program, witness, expected, "100000"]
    if folder is not None:
        folder.mkdir()
        env.update(OXCAIRO_AUDIT_ARTIFACTS=str(folder),OXCAIRO_AUDIT_SHA3_SPANS=str(folder/"sha3"))
        command.extend(folder/file for file in ("pcs","blake3_words","blake","byte_ops"))
    start = time.perf_counter_ns()
    raw = subprocess.check_output(command, env=env, text=True)
    wall = (time.perf_counter_ns()-start)/1e6
    data = dict(re.findall(r"(\w+)=([\w.]+)",raw))
    return {"vm_ms":float(data["elapsed_s"])*1000,"process_ms":wall,"steps":int(data["steps"]),
            "spans":int(data["span_instances"]),"hashed_bytes":int(data["span_input_bytes"]),
            "batches":int(data["blake2s_batches"])}


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for name in ("runner","programs","inputs","artifacts","receipt"):
        cli.add_argument(name,type=Path)
    args=cli.parse_args()
    args.artifacts.mkdir(exist_ok=True)
    result={"vm":fingerprint(args.runner), "cases":{}}
    for shape,suite in itertools.product(("compact","signed"),("blake2s","blake3")):
        name=f"{suite}-{shape}"
        program=args.programs/(name+".packed")
        original=args.inputs/(name+".packed")
        witness=args.inputs/(name+".input")
        expected=args.inputs/f"{suite}-signed.expected"
        case={"reordered_program":fingerprint(program),"original_program":fingerprint(original),
              "private":fingerprint(witness),"public":fingerprint(expected)}
        result["cases"][name]=case
        physical={}
        for mode in ("scalar","auto"):
            folder=args.artifacts/f"{name}-{mode}"
            measured=execute(args.runner,program,witness,expected,mode=="scalar",folder)
            if measured["batches"] != int(mode=="auto" and suite=="blake2s"):
                raise ValueError((name,mode,measured))
            physical[mode]={p.name:fingerprint(p) for p in sorted(folder.iterdir())}
        if physical["scalar"]!=physical["auto"]:
            raise ValueError(f"{name} execution artifacts differ")
        case["physical"]=physical["auto"]
        if suite=="blake3": continue
        rows=[]
        for _ in range(6):
            for order in itertools.permutations(("original","scalar","simd")):
                row={}
                for mode in order:
                    row[mode]=execute(args.runner,original if mode=="original" else program,
                                      witness,expected,mode!="simd")
                    if row[mode]["batches"]!=int(mode=="simd"):
                        raise ValueError((name,mode,row[mode]))
                rows.append(row)
        case["paired"]=rows
        summary={}
        for key in ("vm_ms","process_ms"):
            summary[key]={mode:statistics.median(r[mode][key] for r in rows)
                          for mode in ("original","scalar","simd")}
            ratios=[r["scalar"][key]/r["simd"][key] for r in rows]
            summary[key].update(paired_ratio=statistics.median(ratios),wins=sum(r>1 for r in ratios))
        print(name,rows[0]["scalar"]["steps"],summary,flush=True)
        case["summary"]=summary
    args.receipt.write_text(json.dumps(result,indent=2)+"\n")


if __name__=="__main__":
    main()

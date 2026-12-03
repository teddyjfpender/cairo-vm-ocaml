"""Paired fresh-process and eight-decision session timing with public receipt checks."""
import argparse
import hashlib
import json
import platform
import statistics
import subprocess
import tempfile
import time
import zipfile
from pathlib import Path

from frames import start, request, finish

clock = time.perf_counter_ns
sequence = ("valid","valid","different_tx_list","valid","damaged_forest","valid","inconsistent_join","valid")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def prepare(suite, d, fixtures):
    manifest=json.loads((fixtures/"fixtures.json").read_text())[suite]
    with zipfile.ZipFile(fixtures/"compact.zip") as archive:
        program=archive.read(suite+".packed")
        tape=bytearray(archive.read(suite+".template"))
        public=archive.read(suite+".public")
    with zipfile.ZipFile(fixtures.parent.parent/"bench/pq_declaration_forest/declarations.zip") as archive:
        state=archive.read(suite+".input")
    for i,j,n in manifest["spans"]:
        tape[j:j+n]=state[i:i+n]
    for name,data in (("program",program),("valid.input",tape),("valid.public",public)):
        (d/name).write_bytes(data)
    assert sha(d/"program")==manifest["program_sha256"] and sha(d/"valid.input")==manifest["compact_sha256"]
    for name,pos in (("different_tx_list",110),("inconsistent_join",266)):
        wrong=bytearray(public); wrong[pos]^=1; (d/(name+".public")).write_bytes(wrong)
    damaged=tape.copy(); damaged[-1]^=1; (d/"damaged_forest.input").write_bytes(damaged)
    names={}
    for name in set(sequence):
        names[name]=(d/("damaged_forest.input" if name=="damaged_forest" else "valid.input"),
                     d/(name+".public" if name in ("different_tx_list","inconsistent_join") else "valid.public"))
    return names,public.hex()


def series(mode,exe,work,pin,names,public_hex):
    t0=clock()
    bounds=50000
    if mode=="session":
        proc=start(exe,work/"program",pin,len(sequence),bounds)
    ready=clock()
    per=[]
    for index,name in enumerate(sequence,1):
        begin=clock()
        tape,public=names[name]
        if mode=="session":
            response=request(proc,index,public.read_bytes(),tape.read_bytes())
            ok=response["status"]=="verified"
            receipt=response.get("receipt")
        else:
            result=subprocess.run([exe,"--signed-declaration",work/"program",pin,tape,public,str(bounds)],
                                  capture_output=True,timeout=10)
            ok=result.returncode==0
            receipt=json.loads(result.stdout) if ok else None
            if not ok and result.stdout:
                raise ValueError("one-shot rejected with a receipt")
        if ok!=(name=="valid") or (ok and (receipt["public_hex"]!=public_hex or receipt["program_sha256"]!=pin)):
            raise ValueError(f"unexpected result for {name}")
        per.append((clock()-begin)/1e6)
    if mode=="session":
        finish(proc,len(sequence),3)
    end=clock()
    return {"total_ms":(end-t0)/1e6,"setup_ms":(ready-t0)/1e6 if mode=="session" else 0,
            "request_ms":per,"close_ms":(end-ready)/1e6-sum(per)}


def main(args):
    result={"host":platform.machine()+" "+platform.system()+" "+platform.release(),
            "sequence":sequence,"suites":{}}
    with tempfile.TemporaryDirectory() as tmp:
        cases={}
        for suite in ("blake2s","blake3"):
            work=Path(tmp)/suite
            work.mkdir()
            exe=getattr(args,suite).resolve()
            names,expected=prepare(suite,work,args.fixtures)
            pin=sha(work/"program")
            cases[suite]=(exe,work,pin,names,expected)
            result["suites"][suite]={"program_sha256":pin,"executable_sha256":sha(exe),
                                     "input_sha256":sha(work/"valid.input"),"public_sha256":sha(work/"valid.public"),"pairs":[]}
        for i in range(args.pairs):
            for suite in (list(cases) if i%2==0 else list(reversed(cases))):
                order=("session","one_shot") if i%2 else ("one_shot","session")
                pair={mode:series(mode,*cases[suite]) for mode in order}
                result["suites"][suite]["pairs"].append(pair)
        for suite,out in result["suites"].items():
            pairs=out["pairs"]
            median=statistics.median
            out["median"]={"paired_total_speedup":median(p["one_shot"]["total_ms"]/p["session"]["total_ms"] for p in pairs),
                           "session_setup_ms":median(p["session"]["setup_ms"] for p in pairs)}
            for mode in ("one_shot","session"):
                out["median"][mode+"_total_ms"]=median(p[mode]["total_ms"] for p in pairs)
                out["median"][mode+"_amortized_ms"]=median(p[mode]["total_ms"]/len(sequence) for p in pairs)
                out["median"][mode+"_decisions_ms"]={name:median(x for p in pairs for n,x in zip(sequence,p[mode]["request_ms"]) if n==name)
                                                       for name in dict.fromkeys(sequence)}
    args.output.write_text(json.dumps(result,indent=2)+"\n")


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    for k in ("blake2s","blake3","fixtures","output"):
        cli.add_argument(k,type=Path)
    cli.add_argument("--pairs",type=int,default=21)
    args=cli.parse_args()
    if args.pairs<1:
        cli.error("--pairs must be positive")
    main(args)

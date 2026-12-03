"""Compare three checked public outputs against one fused run on a signed declaration."""
import argparse
import hashlib
import itertools
import json
import os
import platform
import statistics
import subprocess
import tempfile
import time
from pathlib import Path


HISTORICAL_TX = "af412058bd53edd6b1d4ff6483fc9290a336216214fd0d9a289530cf02413e3c"
HISTORICAL_STATE = "44d216c39f876dd75430f2800e3c016b3cce836cc7ea5a06f2a4f1a0fef791d0"
QUALIFIED_JOIN_JSON = "72a4eb5642ee2a12ca15f05a45d69afa2bf9da3954cf7bed35adcd4c19eb57b0"


def fingerprint(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sample(vm, stages, public_bytes=346):
    start = time.perf_counter_ns()
    parts = []
    for program, witness, public in stages:
        run = subprocess.run([vm, program, witness, public, "200000000"],
                             check=True, text=True, capture_output=True)
        fields = dict(item.split("=", 1) for item in run.stdout.split())
        parts.append({key: int(fields[key]) for key in ("steps", "public_bytes")})
        parts[-1]["vm_seconds"] = float(fields["elapsed_s"])
        if "blake2s_batches" in fields:
            parts[-1]["blake2s_batches"] = int(fields["blake2s_batches"])
    wall = (time.perf_counter_ns()-start) / 1e9
    if sum(s["public_bytes"] for s in parts) != public_bytes:
        raise ValueError("wrong length of verified public output")
    return {"stages": parts, "steps": sum(s["steps"] for s in parts),
            "vm_seconds": sum(s["vm_seconds"] for s in parts), "wall_seconds": wall}


def workload(a, suite, n):
    tx = (a.historical/"old-tx.packed", a.inputs/f"{n}-payload", a.inputs/f"{n}-tx-checked.out")
    state = (a.historical/"old-state.packed", a.inputs/f"{n}-state", a.inputs/f"{n}-state-checked.out")
    join = (a.join_packed, a.joins/f"{n}-input", a.joins/f"{n}-output")
    expected = a.candidates/f"{suite}-signed.expected"
    tx_public, state_public, join_public = [x[2].read_bytes() for x in (tx,state,join)]
    if (list(map(len,(tx_public,state_public,join_public))) != [142,110,94]
            or tx_public[:14]+tx_public[62:110]+state_public[46:78] != join_public
            or tx_public+state_public+join_public != expected.read_bytes()):
        raise ValueError("independent transaction, state and join public inputs disagree")
    return {
        "reference": [tx,state,join],
        "full": [(a.candidates/f"{suite}-signed.packed", a.candidates/f"{suite}-signed.input", expected)],
        "compact": [(a.candidates/f"{suite}-compact.packed", a.candidates/f"{suite}-compact.input", expected)]
    }


def main(a):
    # The bytecode identity of the packed reference is established by repacking
    # the retained Cairo JSON, which is pinned by the independent join receipt.
    if fingerprint(a.join_source) != QUALIFIED_JOIN_JSON:
        raise ValueError("wrong qualified standard join JSON")
    with tempfile.TemporaryDirectory() as tmp:
        packed = Path(tmp)/"verified.packed"
        subprocess.run([a.packer, a.join_source, "--pack_program", packed], check=True)
        if packed.read_bytes() != a.join_packed.read_bytes():
            raise ValueError("supplied packed join does not match the qualified standard program")
    if (fingerprint(a.historical/"old-tx.packed"),fingerprint(a.historical/"old-state.packed")) != (HISTORICAL_TX,HISTORICAL_STATE):
        raise ValueError("wrong historical reference pair")
    if any(os.environ.get(x) for x in ("OXCAIRO_AUDIT_SHA3_SPANS","OXCAIRO_AUDIT_ARTIFACTS","OXCAIRO_AUDIT_SCALAR_INPUT")):
        raise ValueError("run without audit exports or scalar input override")

    if a.require_batch and os.environ.get("OXC_PQ_AUDIT_SCALAR") == "1":
        raise ValueError("scalar execution overrides required batch")
    cases = {s:workload(a,s,n) for s,n in (("blake3",1),("blake2s",2))}
    orders = list(itertools.permutations(("reference","full","compact")))
    report = {"boundary":"Historical packed transaction and state programs followed by the separately qualified product Cairo declaration join; one fixed-suite candidate checks the same ordered 142+110+94 public bytes.",
              "host":platform.machine()+" "+platform.system()+" "+platform.release(),
              "vm_sha256":fingerprint(a.vm),"packer_sha256":fingerprint(a.packer),
              "standard_join_json_sha256":fingerprint(a.join_source),"trials_per_suite":a.trials,"suites":{}}
    for suite, variants in cases.items():
        report["suites"][suite] = {
            "stages":{k:[{role:{"name":p.name,"bytes":p.stat().st_size,"sha256":fingerprint(p)}
                          for role,p in zip(("program","witness","public"),stage)} for stage in stages]
                      for k,stages in variants.items()}, "trials":[]}
    for i in range(a.trials):
        for suite in (list(cases) if i%2 == 0 else list(reversed(cases))):
            order = orders[i%len(orders)]
            tests = {name:sample(a.vm,cases[suite][name]) for name in order}
            if a.require_batch:
                for name, observed in tests.items():
                    count = sum(stage["blake2s_batches"] for stage in observed["stages"])
                    if count != int(suite == "blake2s" and name != "reference"):
                        raise ValueError(f"incorrect batch count on {suite} {name}")
            report["suites"][suite]["trials"].append({"order":order, **tests})
    for result in report["suites"].values():
        trials = result["trials"]
        keys = ("steps","vm_seconds","wall_seconds")
        result["median_totals"] = {v:{k:statistics.median(t[v][k] for t in trials) for k in keys}
                                   for v in ("reference","full","compact")}
        result["median_paired_speedups"] = {v:{k:statistics.median(t["reference"][k]/t[v][k] for t in trials)
                                               for k in keys} for v in ("full","compact")}
        if len(trials) > 1:
            result["compact_paired_distribution"] = {}
            for k in ("vm_seconds", "wall_seconds"):
                ratios = [t["reference"][k]/t["compact"][k] for t in trials]
                q1,med,q3 = statistics.quantiles(ratios, n=4, method="inclusive")
                result["compact_paired_distribution"][k] = {
                    "q1":q1,"median":med,"q3":q3,"above_100":sum(r>100 for r in ratios),"pairs":len(ratios)}
    if fingerprint(a.vm) != report["vm_sha256"]:
        raise ValueError("runner changed during benchmark")
    for suite, variants in cases.items():
        for name, stages in variants.items():
            pins = report["suites"][suite]["stages"][name]
            for stage, pin in zip(stages,pins):
                for role, path in zip(("program","witness","public"),stage):
                    if fingerprint(path) != pin[role]["sha256"]:
                        raise ValueError(f"{suite} {name} {role} changed during benchmark")
    a.output.write_text(json.dumps(report,indent=2)+"\n")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for key in ("vm","packer","join-source","join-packed","historical","inputs","joins","candidates","output"):
        cli.add_argument("--"+key,type=Path,required=True)
    cli.add_argument("--require-batch", action="store_true", help="require one native batch only on each fused BLAKE2s run")
    cli.add_argument("--trials",type=int,default=21)
    args = cli.parse_args()
    if args.trials <= 0:
        cli.error("--trials must be positive")
    main(args)

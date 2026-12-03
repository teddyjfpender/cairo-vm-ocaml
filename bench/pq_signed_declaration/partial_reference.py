"""Pair a two-output historical reference with a compact verifier that additionally checks the join."""
import argparse
import json
from pathlib import Path
import statistics

from compare import HISTORICAL_STATE, HISTORICAL_TX, fingerprint, sample


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for name in ("vm","ordinary","inputs","joins","packed","tape","public","output"):
        cli.add_argument(name,type=Path)
    a=cli.parse_args()
    hist=[(a.ordinary/"old-tx.packed",a.inputs/"2-payload",a.inputs/"2-tx-checked.out"),
          (a.ordinary/"old-state.packed",a.inputs/"2-state",a.inputs/"2-state-checked.out")]
    compact=[(a.packed,a.tape,a.public)]
    independent=[hist[0][2].read_bytes(),hist[1][2].read_bytes(),(a.joins/"2-output").read_bytes()]
    if (list(map(len,independent))!=[142,110,94] or b"".join(independent)!=a.public.read_bytes()
        or independent[0][:14]+independent[0][62:110]+independent[1][46:78]!=independent[2]):
        raise ValueError("public inputs do not share the expected binding")
    if [fingerprint(t[0]) for t in hist]!=[HISTORICAL_TX,HISTORICAL_STATE]:
        raise ValueError("wrong historical artifacts")
    cases={"historical":(hist,252),"compact":(compact,346)}
    rows=[]
    for i in range(24):
        order=tuple(cases) if i%2==0 else tuple(reversed(cases))
        row={k:sample(a.vm,*cases[k]) for k in order}
        if row["compact"]["stages"][0]["blake2s_batches"]!=1:
            raise ValueError("SIMD batch not exercised")
        rows.append(row)
    summary={}
    for key in ("steps","vm_seconds","wall_seconds"):
        ratios=[t["historical"][key]/t["compact"][key] for t in rows]
        q1,med,q3=statistics.quantiles(ratios,n=4,method="inclusive")
        summary[key]={"q1":q1,"median":med,"q3":q3,"above_100":sum(r>100 for r in ratios),"pairs":len(rows)}
    pins={p.name:fingerprint(p) for stages,_ in cases.values() for triple in stages for p in triple}
    a.output.write_text(json.dumps({"public_bytes":{"historical":252,"compact":346},
        "vm_sha256":fingerprint(a.vm),"pins":pins,"samples":rows,"speedups":summary},indent=2)+"\n")


if __name__=="__main__":
    main()

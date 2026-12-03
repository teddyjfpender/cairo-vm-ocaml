"""Measure two separately verified BLAKE2s public statements against pinned ordinary programs."""
import argparse
import itertools
import json
from pathlib import Path
import statistics

from compare import fingerprint, sample


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("vm","ordinary","inputs","transactions","forest","tape","output"):
        parser.add_argument(name,type=Path)
    a=parser.parse_args()
    old=json.loads(Path(__file__).with_name("two-stage.json").read_text())["blake2s"]["sha256"]
    def stages(tx,state,witness):
        return [(tx,a.inputs/"2-payload",a.inputs/"2-tx-checked.out"),
                (state,witness,a.inputs/"2-state-checked.out")]
    cases={"historical":stages(a.ordinary/"old-tx.packed",a.ordinary/"old-state.packed",a.inputs/"2-state"),
           "four_word":stages(a.ordinary/"current-transactions.packed",a.ordinary/"current-state.packed",a.inputs/"2-state"),
           "candidate":stages(a.transactions,a.forest,a.tape)}
    pins={str(p.name): fingerprint(p) for stage in cases.values() for triplet in stage for p in triplet}
    for name,digest in pins.items():
        if name!=a.forest.name and old[name]!=digest:
            raise ValueError(f"program or witness pin changed: {name}")
    samples=[]
    for _ in range(4):
        for order in itertools.permutations(cases):
            row={name:sample(a.vm,cases[name],252) for name in order}
            if [s["blake2s_batches"] for s in row["candidate"]["stages"]]!=[0,1]:
                raise ValueError("expected a single batch in the independent state program")
            samples.append(row)
    summary={}
    for ref in ("historical","four_word"):
        summary[ref]={}
        for k in ("steps","vm_seconds","wall_seconds"):
            ratios=[r[ref][k]/r["candidate"][k] for r in samples]
            q1,med,q3=statistics.quantiles(ratios,n=4,method="inclusive")
            summary[ref][k]={"q1":q1,"median":med,"q3":q3,"above_100":sum(v>100 for v in ratios),"pairs":len(ratios)}
    out={"public_bytes":[142,110],"vm_sha256":fingerprint(a.vm),"pins":pins,"samples":samples,"speedups":summary}
    a.output.write_text(json.dumps(out,indent=2)+"\n")


if __name__=="__main__":
    main()

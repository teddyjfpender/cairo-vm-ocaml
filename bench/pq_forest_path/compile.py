"""Compile the experimental transfer variant from the unchanged public/private forest schema."""
import argparse
from pathlib import Path
import shutil
import subprocess

p=argparse.ArgumentParser(description=__doc__)
for n in ("suite","repo","bindings","output","compiler"):p.add_argument(n)
p.add_argument("--path-ops",action="store_true")
args=p.parse_args()
here=Path(__file__).resolve().parent
reference=here.parent/"pq_forest"
out=Path(args.output).resolve()
overlay=out/"source"
overlay.mkdir(parents=True,exist_ok=True)
for name in ("types.cairo","walk.cairo","compile.py","prefixes.py","span.cairo","software_hash.cairo",
             "entry.cairo","join.cairo","relation.cairo"):
    override=here/name
    src=override if name!="compile.py" and override.exists() else reference/name
    shutil.copyfile(src,overlay/name)
text=(overlay/"compile.py").read_text().replace('here.parent/"pq_span"','Path('+repr(str(here.parent/"pq_span"))+')')
(overlay/"compile.py").write_text(text)
if args.path_ops:
    from optimize import apply
    apply(overlay)
subprocess.run(["python3",overlay/"compile.py",args.suite,args.repo,args.bindings,out,args.compiler],check=True)

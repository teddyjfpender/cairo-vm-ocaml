"""Exercise sender admission on a directory extracted from funded-transfers.zip."""
import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

cli = argparse.ArgumentParser(description=__doc__)
for name in ("extracted", "capture", "checkers", "programs"):
    cli.add_argument(name, type=Path)
args = cli.parse_args()
here = Path(__file__).resolve().parent
receipts = json.loads((here / "funded-transfers.json").read_text())
for suite, g in receipts.items():
 p = args.extracted / suite
 with tempfile.TemporaryDirectory() as t:
    t=Path(t);out=t/'published';out.write_bytes(b'preserve')
    for kind in ('suite','parent','updates','new','inventory','expected_length','pin','budget'):
        input=bytearray((p/'audit-input').read_bytes())
        expected=bytearray((p/'expected').read_bytes())
        if kind=='inventory':input[-1]^=1
        if kind in ['parent','updates','new']:expected[{'parent':14,'updates':46,'new':78}[kind]]^=1
        if kind=='expected_length':expected+=b'!'
        (t/'audit').write_bytes(input);(t/'expected').write_bytes(expected)
        checker=args.checkers/('oxcairo-pq-state-'+suite)
        selected=({'blake3':'blake2s','blake2s':'blake3'}[suite] if kind=='suite' else suite)
        pin=g['forest']['program_sha256'] if kind!='pin' else '00'*32
        run=subprocess.run([sys.executable,here/'from_replay.py',selected,args.capture,checker,args.programs/(suite+'-new.packed'),t/'audit',t/'expected',out,pin,'--max-steps',('1' if kind=='budget' else '1000000')],capture_output=True)
        if run.returncode==0 or out.read_bytes()!=b'preserve':raise RuntimeError((suite,kind))
    print(suite,'8 sender negatives passed; previous output preserved')

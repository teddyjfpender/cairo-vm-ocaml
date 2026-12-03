"""Build the checked two-forest transfer program for one experimental suite."""
from pathlib import Path
import argparse
import subprocess
import prefixes

def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for n in ("suite","repo","bindings","out","compiler"): cli.add_argument(n)
    cli.add_argument("--software",action="store_true")
    cli.add_argument("--proof-mode",action="store_true")
    args=cli.parse_args(); here=Path(__file__).resolve().parent; shared=here.parent/"pq_forest"
    out=Path(args.out).resolve();out.mkdir(parents=True,exist_ok=True)
    suite={"blake3":1,"blake2s":2}[args.suite]
    (out/"suite.cairo").write_text(f"const SUITE = {suite};\n")
    types=(shared/"types.cairo").read_text()
    key="a[0]"
    for i in range(1,32):key=f"({key} * 256 + a[{i}])"
    for n in (30,31):
        value="bytes[0]"
        for i in range(1,n): value=f"({value} * 256 + bytes[{i}])"
        types=types.replace(f"EXPR{n}",value)
    (out/"types.cairo").write_text(types.replace("KEY_EXPR",key)
        .replace("EQ32","\n    ".join(f"assert a[{i}] = b[{i}];" for i in range(32)))
        .replace("ZERO32","\n    ".join(f"assert a[{i}] = 0;" for i in range(32))))
    (out/"prefixes.cairo").write_text(prefixes.build(suite))
    root=Path(args.repo)
    roots=[out,here,shared,here.parent/"pq_span",Path(args.bindings),root/"protocol/cairo/pq-os/cairo",root/"protocol/cairo/commitments/cairo",root/"protocol/cairo/starknet-os-program/src/cairo"]
    entry=out/"main.cairo"
    text=(here/"entry.cairo").read_text()
    span=out/"span.cairo"
    if args.software:
        span.write_text((shared/"software_hash.cairo").read_text())
        text=text.replace("%builtins output range_check PROFILE","%builtins output range_check bitwise")
        text=text.replace("range_check_ptr,PROFILE_ptr: felt*","range_check_ptr,bitwise_ptr: BitwiseBuiltin*")
        text=text[:text.index("    let bitwise_ptr = cast(PROFILE_ptr")]+"    execute(input,input_size);\n    return ();\n}\n"
    else:
        if args.proof_mode: cli.error("the experimental byte-span layout has no proof encoding")
        span.write_text((shared/"span.cairo").read_text())
        text=text.replace("PROFILE",args.suite+"_bytes")
    entry.write_text(text)
    subprocess.run([args.compiler,*(["--proof_mode"] if args.proof_mode else []),str(entry),"--cairo_path",":".join(map(str,roots)),"--output",str(out/"program.json")],check=True)
if __name__=="__main__":main()

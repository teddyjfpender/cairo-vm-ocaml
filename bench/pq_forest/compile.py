"""Build the checked two-forest transfer program for one experimental suite."""
from pathlib import Path
import argparse
import subprocess

def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for n in ("suite","repo","bindings","out","compiler"): cli.add_argument(n)
    args=cli.parse_args(); here=Path(__file__).resolve().parent
    out=Path(args.out).resolve();out.mkdir(parents=True,exist_ok=True)
    suite={"blake3":1,"blake2s":2}[args.suite]
    (out/"suite.cairo").write_text(f"const SUITE = {suite};\n")
    types=(here/"types.cairo").read_text()
    key="a[0]"
    for i in range(1,32):key=f"({key} * 256 + a[{i}])"
    for n in (30,31):
        value="bytes[0]"
        for i in range(1,n): value=f"({value} * 256 + bytes[{i}])"
        types=types.replace(f"EXPR{n}",value)
    (out/"types.cairo").write_text(types.replace("KEY_EXPR",key)
        .replace("EQ32","\n    ".join(f"assert a[{i}] = b[{i}];" for i in range(32)))
        .replace("ZERO32","\n    ".join(f"assert a[{i}] = 0;" for i in range(32))))
    frame=(here.parent/'pq_span/frame_digest.cairo').read_text().replace(", keccak_ptr: KeccakBuiltin*","")
    frame = frame.replace("    let (local length) = alloc();\n    unpack(size, length, 4);\n","")
    frame = frame.replace("length[0], length[1], length[2], length[3]", "0, 0, 0, size")
    (out/"framed.cairo").write_text("from span import span_digest\nfrom starkware.cairo.common.alloc import alloc\nfrom starkware.cairo.common.cairo_builtins import BitwiseBuiltin\nfrom pstc.byte_ops import unpack\n"+frame)
    root=Path(args.repo)
    roots=[out,here,here.parent/"pq_span",Path(args.bindings),root/"protocol/cairo/pq-os/cairo",root/"protocol/cairo/commitments/cairo",root/"protocol/cairo/starknet-os-program/src/cairo"]
    entry=out/"main.cairo"
    entry.write_text((here/"entry.cairo").read_text().replace("PROFILE",args.suite+"_bytes"))
    subprocess.run([args.compiler,str(entry),"--cairo_path",":".join(map(str,roots)),"--output",str(out/"program.json")],check=True)
if __name__=="__main__":main()

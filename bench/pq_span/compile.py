"""Compile a separate fixed-suite source-identity or full PSTC state experiment."""
import argparse
from pathlib import Path
import shutil
import subprocess
import transactions
import envelope
import declarations
import byte_ops


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=["blake2s", "blake3"])
    parser.add_argument("case", choices=["source", "state", "transactions", "declarations"])
    parser.add_argument("repo", type=Path)
    parser.add_argument("bindings", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--compiler", default="cairo-compile")
    parser.add_argument("--checked-envelope", action="store_true")
    parser.add_argument("--byte-ops", action="store_true")
    args = parser.parse_args()
    if args.byte_ops and not (args.case == "declarations" or (args.case == "transactions" and args.checked_envelope)):
        parser.error("--byte-ops requires declarations or checked-envelope transactions")
    if args.checked_envelope and args.case != "transactions":
        parser.error("--checked-envelope requires the transactions program")
    here = Path(__file__).resolve().parent
    out = args.out.resolve()
    (out / "pq_os").mkdir(parents=True, exist_ok=False)
    repo = args.repo.resolve()
    product = repo / "protocol/cairo/pq-os"
    suite = 1 if args.suite == "blake3" else 2
    name = args.suite + "_bytes"
    (out / "suite.cairo").write_text(f"const SUITE = {suite};\n")
    shutil.copyfile(here / "hash.cairo", out / "pq_os/hash.cairo")
    frame = (product / "cairo/pq_os/frame.cairo").read_text()
    # All existing domain, owner, size, byte and cached-empty checks are preserved.
    start = frame.index("func hash_frame_words{")
    end = frame.index("func empty{", start)
    short = frame.index("    // All native node frames")
    context = frame.index("    assert_nn_le(kind - 1, 3);", short)
    imports = "from span import span_digest\nfrom pstc.byte_ops import unpack\n"
    (out / "pq_os/frame.cairo").write_text(imports + frame[:short] + frame[context:start]
                                          + (here / "frame_digest.cairo").read_text() + "\n" + frame[end:])
    # Materialize fixed-width node bytes with the same 32 Cairo equalities.
    # Keep the general copy for all other sizes.
    node_paths = (args.bindings.resolve(), product / "cairo",
                  repo / "protocol/cairo/starknet-os-program/src/cairo",
                  repo / "protocol/cairo/commitments/cairo")
    node = next(root / "pstc/node_hash.cairo" for root in node_paths
                if (root / "pstc/node_hash.cairo").is_file()).read_text()
    signature = "func copy(source: felt*, destination: felt*, size: felt) {"
    if node.count(signature) != 1:
        raise ValueError("node copy ABI changed")
    direct = "\n".join(f"        assert destination[{i}] = source[{i}];" for i in range(32))
    (out / "pstc").mkdir()
    (out / "pstc/node_hash.cairo").write_text(node.replace(
        signature, signature + "\n    if (size == 32) {\n" + direct + "\n        return ();\n    }"))
    source = product / "main.cairo" if args.case == "state" else here.parent / "pq_state/source_identity.cairo"
    declaration, body = source.read_text().split("\n", 1)
    if declaration != "%builtins output range_check bitwise keccak":
        raise ValueError("source program builtin ABI changed")
    (out / "checked_body.cairo").write_text(body)
    entry = out / "main.cairo"
    entry.write_text(f"""%builtins output range_check keccak {name}
from checked_body import main as audit
from starkware.cairo.common.cairo_builtins import BitwiseBuiltin, KeccakBuiltin

func main{{output_ptr: felt*, range_check_ptr, keccak_ptr: KeccakBuiltin*, {name}_ptr: felt*}}() {{
    alloc_locals;
    local initial: felt* = output_ptr;
    let bitwise_ptr = cast({name}_ptr, BitwiseBuiltin*);
    local last: felt*;
    with bitwise_ptr {{
        audit();
        assert last = cast(bitwise_ptr, felt*);
    }}
    let {name}_ptr = last;
    return ();
}}
""")
    if args.case == "transactions":
        body = transactions.entry((product / "transactions.cairo").read_text(), name)
        if args.checked_envelope:
            body = envelope.entry(body)
            sha3 = (product / "cairo/pq_os/envelope_sha3.cairo").read_text()
            (out / "pq_os/envelope_sha3.cairo").write_text(envelope.sha3(sha3))
        entry.write_text(byte_ops.prepare(out, body, equality=False) if args.byte_ops else body)
    if args.case == "declarations":
        body = declarations.prepare(product, out, name)
        entry.write_text(byte_ops.prepare(out, body, equality=True) if args.byte_ops else body)
    roots = [out, here, args.bindings.resolve(), product / "cairo",
             repo / "protocol/cairo/starknet-os-program/src/cairo", repo / "protocol/cairo/commitments/cairo"]
    subprocess.run([args.compiler, str(entry), "--cairo_path", ":".join(map(str, roots)),
                    "--output", str(out / "program.json")], check=True)


if __name__ == "__main__":
    main()

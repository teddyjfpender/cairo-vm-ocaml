"""Compose one supported signed Declare with the checked primary/alias forest."""
import argparse
from pathlib import Path
import shutil
import subprocess


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("unexpected compiler input around " + old)
    return text.replace(old, new)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("suite", choices=("blake2s", "blake3"))
    for arg in ("tx", "forest", "perseverance", "bindings", "new_dir", "compiler"):
        cli.add_argument(arg, type=Path)
    cli.add_argument("--compact", action="store_true", help="represent the signed attachment by its authenticated forest bytes")
    args = cli.parse_args()
    here = Path(__file__).resolve().parent
    definitions = here.parent / "pq_declaration_forest"
    out = args.new_dir.resolve()
    out.mkdir()
    kind = args.suite + "_bytes"
    (out / "main.cairo").write_text((here / ("compact.cairo" if args.compact else "main.cairo")).read_text().replace("PROFILE", kind))
    for name in ("types", "prefixes", "suite"):
        shutil.copyfile(args.forest / (name + ".cairo"), out / (name + ".cairo"))
    shutil.copyfile(args.forest / "span.cairo", out / "forest_span.cairo")
    for name in ("walk", "relation", "join", "class_binding"):
        src = (definitions / (name + ".cairo")).read_text()
        (out / (name + ".cairo")).write_text(src.replace("from span import", "from forest_span import"))
    state = (args.forest / "main.cairo").read_text().split("\n", 1)[1].split("func main{")[0]
    state = state.replace("from span import", "from forest_span import")
    state = once(state, "(input: felt*,size: felt) {", "(input: felt*,size: felt) -> (declared: Declared*) {")
    state = once(state, "let output_ptr = output_ptr+110;\n    return ();",
                 "let output_ptr = output_ptr+110;\n    return (declared=records);")
    (out / "state_body.cairo").write_text(state)
    tx = (args.tx / "main.cairo").read_text().split("\n", 1)[1]
    head, entry = tx.split("func main{")
    if "validate(record, 385);" not in head or "validate(input, 72);" not in entry:
        raise ValueError("transaction overlay must be built with --checked-envelope")
    # The forest checks the full role-1 preimage and our caller binds its exact
    # Sierra bytes and full class key to this single signed declaration.
    first = head.index("        let (local artifact) = alloc();")
    finish = head.index("        return (signed=tx, signed_size=371);", first)
    block = head[first:finish]
    if "equal(source_id, tx + 229, 32);" not in block or "tx + 375, source_len)" not in block:
        raise ValueError("source identity check changed")
    head = head[:first] + "        assert_nn_le(29 + source_len, 8 * 1024 * 1024);\n" + head[finish:]
    implicit, entry = entry.split("}() {", 1)
    _, body = entry.split("    %}\n", 1)
    source_argument = ""
    if args.compact:
        source_argument = ", attached_source: felt*"
        shutil.copyfile(here / "attached_source.cairo", out / "attached_source.cairo")
        head = once(head, "from pq_os.envelope_sha3 import payload_hash", "from attached_source import payload_hash")
        body = once(body, "payload_hash(input, input_size)", "payload_hash(input, input_size, attached_source)")
        # The caller requires exactly one PVDC record. After consuming its
        # header, the attachment is wholly represented by attached_source.
        head = once(head,
                    "return entries(descriptor, genesis, data + 4 + size, available - 4 - size, count - 1, index + 1, next);",
                    "assert count = 1;\n    assert available = 4 + size;\n    return (root=next);")
    (out / "tx_body.cairo").write_text(head + "func execute_tx{" + implicit +
                                        "}(input: felt*, input_size: felt" + source_argument + ") {\n    alloc_locals;\n" + body)
    cairo = args.perseverance.resolve() / "protocol/cairo"
    paths = [out, args.tx.resolve(), here.parent / "pq_span", args.bindings.resolve(),
             cairo / "pq-os/cairo", cairo / "commitments/cairo", cairo / "starknet-os-program/src/cairo"]
    subprocess.run([args.compiler, out / "main.cairo", "--cairo_path", ":".join(map(str,paths)),
                    "--output", out / "program.json"], check=True)


if __name__ == "__main__":
    main()

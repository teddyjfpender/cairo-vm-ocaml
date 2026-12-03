"""Construct an internal candidate key for each admitted or Cairo-created trie record."""
from pathlib import Path

PROFILE = Path("starkware/starknet/core/os/profiled")


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"unexpected Cairo adapter input near {old[:45]}")
    return text.replace(old, new)


def adapt(out, bindings, product, os_cairo):
    roots = [bindings, product / "cairo", os_cairo]

    def overlay(rel, transform):
        src = next(path / rel for path in roots if (path / rel).is_file())
        dest = out / rel
        dest.parent.mkdir(exist_ok=True, parents=True)
        dest.write_text(transform(src.read_text()))

    overlay(PROFILE / "environment.cairo", lambda s: replace_once(
        s, "struct Record {", "struct Record {\n    candidate: felt,"))
    for path, owner in ((PROFILE / "inventory.cairo", "kind"), ("pq_base/node.cairo", "env.kind")):
        overlay(path, lambda s: replace_once(s, f"Record(kind={owner},",
                f"Record(candidate={owner} * 256 + node.digest[0], kind={owner},"))
    def nodes(text):
        text = replace_once(text, "Record(kind=env.kind,",
                            "Record(candidate=env.kind * 256 + node.digest[0], kind=env.kind,")
        start, end = text.index("func prefix("), text.index("// A prefix match")
        prefix = (Path(__file__).parent / "lookup_prefix.cairo").read_text()
        text = text[:start] + prefix + "\n" + text[end:]
        text = replace_once(text, "prefix(records, last, stride, env.kind, digest[0])",
                            "prefix(records, last, stride, env.kind * 256 + digest[0])")
        start, end = text.index("    let (matches)"), text.index("    if (candidate == last)")
        # The key is only a prefilter. A hit still checks kind, all digest bytes and owner.
        return text[:start] + """    if (candidate.kind == env.kind) {
        let (matches) = same(candidate.node.digest, digest, env.width);
        if (matches == 1) {
            let (owner_matches) = same(candidate.owner, env.owner, 32);
            if (owner_matches == 1) {
                return (record=candidate, found=1);
            }
        }
    }
""" + text[end:]
    overlay(Path("pq_os/nodes.cairo"), nodes)

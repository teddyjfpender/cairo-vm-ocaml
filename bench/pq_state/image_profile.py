import argparse
import json
import struct
import subprocess
import tempfile
from bisect import bisect_right
from collections import Counter
from pathlib import Path

parser = argparse.ArgumentParser(
    description="Profile authenticated Perseverance class openings against independently replayed wallet receipts."
)
parser.add_argument(
    "captures",
    type=Path,
    help="directory containing the two wallet observer.json archives",
)
parser.add_argument(
    "programs", type=Path, help="pq-snos release build output directory"
)
parser.add_argument("audit", type=Path, help="OxCairo audit executable")
parser.add_argument("output", type=Path, help="destination JSON report")
args = parser.parse_args()
root = args.captures
vm = args.audit.resolve()
out = []
with tempfile.TemporaryDirectory() as td:
    d = Path(td)
    for f in sorted(root.rglob("observer.json")):
        report = json.loads(f.read_text())["report"]["replay"]
        desc = (f.parent / "archive/payload").read_bytes()[6:20]
        for storage in (False, True):
            r = report["declared_storage_replay" if storage else "declared_pure_replay"]
            call = r["class_image_calls"][0]
            steps = r["class_image_checks"][0]["n_steps"]
            raw = (
                f.parent / "archive" / ("class-" + call["source_id"] + "-executable")
            ).read_bytes()
            casm = json.loads(raw)
            words = [int(w, 16).to_bytes(32, "big") for w in casm["bytecode"]]
            seg = casm["bytecode_segment_lengths"]
            hints = casm["hints"]
            entries = casm["entry_points_by_type"]["EXTERNAL"]
            public = (
                b"PVID\0\1"
                + desc
                + bytes.fromhex(call["compiled_id"] + call["selector"])
                + struct.pack(
                    ">HHBBB",
                    call["offset"],
                    len(words),
                    len(seg),
                    len(hints),
                    len(entries),
                )
                + b"".join(words)
                + b"".join(struct.pack(">H", v) for v in seg)
            )
            for pc, [hint] in hints:
                if "AllocSegment" in hint:
                    kind, v = 0, 0
                elif "TestLessThanOrEqual" in hint:
                    kind, v = (
                        1,
                        int(hint["TestLessThanOrEqual"]["lhs"]["Immediate"], 16),
                    )
                else:
                    kind, v = (
                        2,
                        int(
                            hint["SystemCall"]["system"]
                            .get("BinOp", {})
                            .get("b", {})
                            .get("Immediate", "0"),
                            16,
                        ),
                    )
                public += struct.pack(">HBI", pc, kind, v)
            public += b"".join(
                int(e["selector"], 16).to_bytes(32, "big")
                + struct.pack(">H", e["offset"])
                for e in entries
            )
            (d / "input").write_bytes(public + raw)
            (d / "public").write_bytes(public + bytes.fromhex(call["instruction"]))
            file = (
                "pq-casm-storage-image-v1.json" if storage else "pq-casm-image-v1.json"
            )
            prog = args.programs / file
            subprocess.run(
                [
                    vm,
                    "--image-transcript",
                    prog,
                    d / "input",
                    d / "public",
                    str(steps),
                    d / "pc",
                ],
                check=True,
                stdout=subprocess.DEVNULL,
                text=True,
            )
            funcs = sorted(
                (v["pc"], k)
                for k, v in json.loads(prog.read_bytes())["identifiers"].items()
                if v.get("type") == "function"
            )
            starts = [v for v, k in funcs]
            counts = Counter()
            for line in (d / "pc").read_text().splitlines():
                pc, n = map(int, line.split())
                i = bisect_right(starts, pc) - 1
                counts[funcs[i][1] if i >= 0 else "<entry>"] += n
            if sum(counts.values()) != steps:
                raise ValueError("PC count differs from the independent wallet receipt")
            suite = {1: "BLAKE3", 2: "BLAKE2s"}[int.from_bytes(desc[6:8], "big")]
            out.append(
                {
                    "suite": suite,
                    "storage": storage,
                    "steps": steps,
                    "counts": dict(counts.most_common()),
                }
            )
            print(suite, storage, steps, counts.most_common(4))
if sorted((row["suite"], row["storage"]) for row in out) != [
    ("BLAKE2s", False),
    ("BLAKE2s", True),
    ("BLAKE3", False),
    ("BLAKE3", True),
]:
    raise ValueError(
        "expected pure and storage images from exactly one archive per suite"
    )
args.output.write_text(json.dumps(out, indent=2) + "\n")

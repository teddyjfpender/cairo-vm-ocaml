"""Expand the selected fixed-suite canonical u128 rows into Cairo byte-addressable program data."""
from pathlib import Path
import re


def adapt(frame: str, table: Path, output: Path, suite: int, partial: bool) -> str:
    words = table.read_text().splitlines()
    if words[:1] != ["func entries() {"] or words[-2:] != ["    ret;", "}"]:
        raise ValueError("unexpected canonical empty table structure")
    entries = [re.fullmatch(r"    dw ([0-9]+);", line) for line in words[1:-2]]
    if len(entries) != 2 * 2 * 257 * 2 or not all(entries):
        raise ValueError("unexpected canonical empty table extent")
    halves = [int(row[1]) for row in entries]
    if any(half >= 2**128 for half in halves):
        raise ValueError("noncanonical empty table limb")
    start = (suite-1) * 2 * 257 * 2
    data = b"".join(n.to_bytes(16, "little") for n in halves[start:start + 2*257*2])
    if partial:
        heights = [0, *range(241, 257)]
        data = b"".join(data[(kind*257 + h)*32:(kind*257 + h+1)*32]
                        for kind in range(2) for h in heights)
        packed = "".join(f"    dw {w};\n" for w in halves[start:start + 2*257*2])
        (output / "empty_packed.cairo").write_text("func entries() {\n" + packed + "    ret;\n}\n")
    rows = "".join(f"    dw {b};\n" for b in data)
    (output / "empty_bytes.cairo").write_text("func entries() {\n" + rows + "    ret;\n}\n")
    begin = frame.index("    // Each dimension is bounded", frame.index("func cached_empty{"))
    end = frame.index("\n}", begin)
    checks = """    assert algorithm = SUITE;
    assert_nn_le(kind - 2, 1);
    assert_nn_le(height, 256);
"""
    if partial:
        checks += """    let (base) = get_label_location(label_value=byte_entries);
    local hot: felt* = base + (kind - 2) * 17 * 32;
    if (height == 0) {
        return (digest=hot);
    }
    let high = is_le(241, height);
    if (high != 0) {
        return (digest=hot + (height - 240) * 32);
    }
    let (packed) = get_label_location(label_value=packed_entries);
    local row: felt* = packed + 2 * ((kind - 2) * 257 + height);
"""
        cold = frame.index("    let (local limbs) = alloc();", begin)
        return ("from empty_packed import entries as packed_entries\n" +
                frame[:begin] + checks + frame[cold:])
    return frame[:begin] + checks + """    let (base) = get_label_location(label_value=byte_entries);
    let row = base + ((kind - 2) * 257 + height) * 32;
    return (digest=row);""" + frame[end:]

"""Check that both state programs reject malformed inventories before output comparison."""
import argparse
from pathlib import Path
import subprocess
import tempfile


def inventories(data):
    pos = len(data) - int.from_bytes(data[18:22], "big")
    inv = data[pos:]
    assert inv[:14] == b"PSTC/NODES/v1\0"
    count = int.from_bytes(inv[28:32], "big")
    offset = 32
    rows = []
    for _ in range(count):
        size = int.from_bytes(inv[offset+66:offset+70], "big")
        rows.append(inv[offset:offset+70+size])
        offset += 70+size
    assert offset == len(inv) and len(rows) > 1

    def assemble(changes):
        records = inv[:28] + len(changes).to_bytes(4, "big") + b"".join(changes)
        return data[:18] + len(records).to_bytes(4, "big") + data[22:pos] + records

    yield "duplicate authenticated record", assemble([rows[0], *rows])
    yield "out of order", assemble([rows[1], rows[0], *rows[2:]])
    yield "missing records", assemble([])
    for name, offset in (("wrong owner", 32), ("digest collision at first byte", 64)):
        changed = bytearray(rows[0])
        changed[offset] ^= 1
        yield name, assemble([changed, *rows[1:]])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("vm", "baseline", "candidate", "input", "expected"):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "input.bin"
        for name, data in inventories(args.input.read_bytes()):
            path.write_bytes(data)
            for program in [args.baseline, args.candidate]:
                proc = subprocess.run([args.vm, program, path, args.expected, "4000000"],
                                      capture_output=True, text=True)
                if proc.returncode == 0 or "Cairovm__Errors.Vm_error" not in proc.stderr:
                    raise ValueError(f"expected Cairo rejection for {name}, got {proc.stderr}")
            print(f"both rejected {name}")


if __name__ == "__main__":
    main()

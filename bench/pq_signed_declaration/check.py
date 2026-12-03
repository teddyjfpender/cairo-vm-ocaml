"""Check both representations against the same externally supplied public statements."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

DOMAIN = b"L1PQ/v1/payload\0"
HEADER = 461


def flipped(data, index):
    return data[:index] + bytes([data[index] ^ 1]) + data[index + 1:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("audit", "full_program", "compact_program", "payload", "forest",
                 "tx_output", "state_output", "join_output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    payload, forest = args.payload.read_bytes(), args.forest.read_bytes()
    source = payload[HEADER:]
    pos = forest.index(source)
    assert len(source) and forest.count(source) == 1
    outputs = [args.tx_output.read_bytes(), args.state_output.read_bytes(), args.join_output.read_bytes()]
    assert list(map(len, outputs)) == [142, 110, 94]
    expected = b"".join(outputs)
    size = len(payload).to_bytes(4, "big")
    full, compact = size + payload + forest, payload[:HEADER] + forest
    with tempfile.TemporaryDirectory() as directory:
        base = Path(directory)
        def check(program, tape, public, *, failure=False):
            inp, out, record = (base / n for n in ("input", "expected", "call"))
            inp.write_bytes(tape)
            out.write_bytes(public)
            result = subprocess.run([args.audit, program, inp, out, "1000000"],
                                    env=dict(os.environ, OXCAIRO_AUDIT_SHA3_SPANS=str(record)),
                                    text=True, capture_output=True)
            if failure:
                if result.returncode == 0 or "Cairovm__Errors.Vm_error" not in result.stderr:
                    raise AssertionError((program, result.stdout, result.stderr))
                return
            result.check_returncode()
            first, second = ((DOMAIN, payload) if program == args.full_program else
                             (DOMAIN + payload[:HEADER], source))
            digest = hashlib.sha3_384(first + second).digest()
            reference = (len(first).to_bytes(4, "big") + first +
                         len(second).to_bytes(4, "big") + second + digest)
            assert record.read_bytes() == reference
            assert expected[62:110] == expected[266:314] == digest

        changed = flipped(payload, len(payload) - 1)
        digest = hashlib.sha3_384(DOMAIN + changed).digest()
        repinned = expected[:62] + digest + expected[110:266] + digest + expected[314:]
        check(args.full_program, full, expected)
        check(args.compact_program, compact, expected)
        check(args.full_program, size + changed + forest, repinned, failure=True)
        changed_forest = flipped(forest, pos + len(source) - 1)
        check(args.compact_program, payload[:HEADER] + changed_forest, repinned, failure=True)
        for program, tape, offset in ((args.full_program, full, 4), (args.compact_program, compact, 0)):
            for malformed in (tape[:-1], tape + b"\0", flipped(tape, offset + 71),
                              flipped(tape, offset + 76), flipped(tape, offset + 346),
                              flipped(tape, offset + 460)):
                check(program, malformed, expected, failure=True)
    print("2 exact statements and SHA3 transcripts matched; 14 malformed declarations rejected")


if __name__ == "__main__":
    main()

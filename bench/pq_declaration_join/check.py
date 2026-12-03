"""Check a real one-Declare join, including malformed witnesses with independently recomputed pins."""
import argparse
import hashlib
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from blake3 import blake3
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec, utils


def u32(n):
    return n.to_bytes(4, "big")


def read32(b, offset):
    return int.from_bytes(b[offset:offset + 4], "big")


def wire(payload, body):
    return u32(len(payload)) + u32(len(body)) + payload + body


def public(h, payload, body):
    return payload[6:20] + hashlib.sha3_384(b"L1PQ/v1/payload\0" + payload).digest() + h(body).digest()


def unpack_rows(body):
    offset, result = 20, []
    for _ in range(read32(body, 16)):
        start = offset
        tag = body[offset]
        if tag in (1, 2):
            offset += 97
        elif tag == 3:
            src_len = read32(body, offset + 33)
            offset += 41 + src_len + read32(body, offset + 37 + src_len)
        else:
            raise ValueError("unexpected fixture change")
        result.append(body[start:offset])
    if offset != len(body):
        raise ValueError("trailing fixture writes")
    return result


def run(args):
    data = args.input.read_bytes()
    n, m = read32(data, 0), read32(data, 4)
    payload, body = data[8:8+n], data[8+n:]
    if len(body) != m or read32(payload, 68) != 1 or payload[76:82] != b"PVDC\0\1":
        raise ValueError("requires the one-Declare fixture")
    h = blake3 if args.suite == "blake3" else hashlib.blake2s
    if public(h, payload, body) != args.expected.read_bytes():
        raise ValueError("fixture fails independent public pins")
    records = unpack_rows(body)
    full, alias = [i for i, r in enumerate(records) if r[0] == 3]
    if records[full][37:43] == b"PVSI\0\1":
        full, alias = alias, full
    directory = TemporaryDirectory()
    folder = Path(directory.name)
    checks = []

    def probe(label, p, rows, *, valid=False, stale=False):
        ordered = body[:16] + u32(len(rows)) + b"".join(rows)
        inp, exp = folder/"input", folder/"expected"
        inp.write_bytes(wire(p, ordered))
        exp.write_bytes(args.expected.read_bytes() if stale else public(h, p, ordered))
        out = subprocess.run([args.vm, args.program, inp, exp, "100000000"], capture_output=True, text=True)
        if (out.returncode == 0) != valid:
            raise AssertionError(f"{label}: {out.stdout} {out.stderr}")
        if not valid and not stale and "public statement mismatch" in out.stderr:
            raise AssertionError(f"{label}: only rejected stale public hash")
        checks.append(label)

    def flip(b, i):
        return b[:i] + bytes([b[i] ^ 1]) + b[i+1:]

    probe("original", payload, records, valid=True)
    probe("fresh pins for reordered rows", payload, list(reversed(records)), valid=True)
    probe("stale writes pin", payload, list(reversed(records)), stale=True)
    for label, i in [("signed source id", 86+229), ("signed compiled id", 86+261),
                     ("first signed source byte", 461), ("last signed source byte", len(payload)-1)]:
        probe(label, flip(payload, i), records)
    for label, row, i in [("class key",full,1),("Sierra byte",full,37),("CASM byte",full,len(records[full])-1),
                          ("alias key",alias,1),("alias source tag",alias,37),("alias compiled id",alias,len(records[alias])-1)]:
        copy = list(records)
        copy[row] = flip(copy[row], i)
        probe(label, payload, copy)
    # A second genuinely signed test declaration uses the public fixture key.
    # Interleave its rows with the real source/index pair, independent of record ordering.
    source, casm = b"second Sierra fixture", b"second CASM fixture"
    descriptor = payload[6:20]
    def role(tag, data):
        return h(b"PVID\0\1" + descriptor + bytes([tag]) + data).digest()
    full_id = role(1, len(source).to_bytes(8, "big") + source)
    compiled = role(2, len(casm).to_bytes(8, "big") + casm)
    unsigned = bytearray(payload[86:86+293])
    unsigned[101:133] = (1).to_bytes(32, "big")
    unsigned[229:293] = full_id + compiled
    key = ec.derive_private_key(int.from_bytes(b"\x07" * 32, "big"), ec.SECP256R1())
    digest = h(bytes(unsigned)).digest()
    method = ec.ECDSA(utils.Prehashed(hashes.SHA256()), deterministic_signing=True)
    der = key.sign(digest, method)
    key.public_key().verify(der, digest, method)
    r, s = utils.decode_dss_signature(der)
    order = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
    sig = b"PVS1\0\1" + r.to_bytes(32, "big") + min(s, order-s).to_bytes(32, "big")
    signed = bytes(unsigned) + len(sig).to_bytes(8, "big") + sig
    second = b"PVDC\0\1" + u32(len(signed)) + signed + u32(len(source)) + source
    handle = (int.from_bytes(role(8, full_id), "big") % 2**250).to_bytes(32, "big")
    def class_row(key, left, right):
        return b"\x03" + key + u32(len(left)) + left + u32(len(right)) + right
    second_rows = [class_row(full_id, source, casm),
                   class_row(role(10, handle), b"PVSI\0\1" + full_id, b"PVCI\0\1" + compiled)]
    mixed = payload[:68] + u32(2) + u32(len(second)) + second + payload[72:]
    probe("two signed declarations with interleaved rows", mixed,
          second_rows[:1] + records + second_rows[1:], valid=True)
    probe("missing index", payload, [r for i,r in enumerate(records) if i != alias])
    probe("duplicate class write", payload, records+[records[full]])
    probe("class removal", payload, records+[b"\x04"+records[full][1:33]])
    probe("reused rows", payload[:68]+u32(2)+payload[72:]*2, records)
    directory.cleanup()
    return checks


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=["blake3", "blake2s"])
    for field in ["vm","program","input","expected"]:
        parser.add_argument(field, type=Path)
    for case in run(parser.parse_args()):
        print(case)

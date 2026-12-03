"""Cross-check byte operation records against signed input and ordered class rows."""
import argparse
import hashlib
from pathlib import Path
from io import BytesIO


def check(suite, blob, public, transcript):
    if suite == "blake3":
        from blake3 import blake3 as h
    else:
        h = hashlib.blake2s
    def u32(buf, start):
        return int.from_bytes(buf[start:start+4], "big")
    equality = []
    if len(public) == 142:
        payload = blob
        n = len(payload)
        payload_offset = 0
        if (public[:62] != payload[6:68]
                or public[62:110] != hashlib.sha3_384(b"L1PQ/v1/payload\0"+payload).digest()):
            raise ValueError("transaction input not bound to supplied public bytes")
    else:
        payload_offset = 8
        n, size = u32(blob, 0), u32(blob, 4)
        payload, body = blob[8:8+n], blob[8+n:]
        if (len(body) != size or public != payload[6:20] + hashlib.sha3_384(b"L1PQ/v1/payload\0"+payload).digest() + h(body).digest()):
            raise ValueError("input not bound to supplied public bytes")
        sources = {}
        at = 20
        for _ in range(u32(body, 16)):
            tag = body[at]
            if tag in (1, 2):
                at += 97
            elif tag == 3:
                length = u32(body, at+33)
                sources[body[at+1:at+33]] = (8+n+at+37, length)
                at += 41+length+u32(body, at+37+length)
            else:
                raise ValueError("invalid write")
        if at != size:
            raise ValueError("trailing ordered changes")
        at = 72
        for _ in range(u32(payload, 68)):
            size = u32(payload, at)
            start = at + 4
            if payload[start:start+6] == b"PVDC\0\1":
                identity = payload[start+239:start+271]
                src, length = sources[identity]
                if u32(payload, start+381) != length:
                    raise ValueError("source length mismatch")
                equality.append((src, 8+start+385, length))
            at = start+size
        if at != n:
            raise ValueError("trailing signed records")
    stream = BytesIO(transcript)
    def take(k):
        data = stream.read(k)
        if len(data) != k:
            raise ValueError("truncated record")
        return data
    def number():
        return int.from_bytes(take(4), "big")
    if take(6) != b"PQBO\0\1":
        raise ValueError("unknown byte op transcript")
    segment = number()
    def ref():
        return number(), number()
    def outputs():
        return [int.from_bytes(take(32), "little") for _ in range(5)]
    message = b"L1PQ/v1/payload\0"+payload
    rates = len(message)//104
    for i in range(rates):
        if take(1) != b"\0" or number() != 104:
            raise ValueError("missing full rate")
        pointer = ref()
        block = take(104)
        if (block != message[104*i:104*(i+1)]
                or (i > 0 and pointer != (segment, payload_offset+104*i-16))
                or (i == 0 and pointer == (segment, payload_offset))):
            raise ValueError("rate input binding")
        if outputs() != [int.from_bytes(block[j:j+25],"little") for j in range(0,104,25)]:
            raise ValueError("rate output binding")
    for left, right, k in equality:
        if take(1) != b"\1" or number() != k:
            raise ValueError("missing equality")
        for off in [left,right]:
            if ref() != (segment, off) or take(k) != blob[off:off+k]:
                raise ValueError("equality input binding")
        if blob[left:left+k] != blob[right:right+k] or outputs() != [1,0,0,0,0]:
            raise ValueError("equality output binding")
    if stream.read(1):
        raise ValueError("surplus byte operation")
    return rates, len(equality)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("suite", choices=["blake3","blake2s"])
    for name in ("input","public","transcript"):
        cli.add_argument(name, type=Path)
    a = cli.parse_args()
    print("verified rates=%d equality_pairs=%d" % check(a.suite, a.input.read_bytes(), a.public.read_bytes(), a.transcript.read_bytes()))

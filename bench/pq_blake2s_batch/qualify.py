"""Compare both sanitized native binaries with independent hashlib on two-span inputs."""
import argparse
import hashlib
import random
import struct
import subprocess
from pathlib import Path


def real_records(path):
    with path.open("rb") as stream:
        def take(length):
            data = stream.read(length)
            if len(data) != length:
                raise ValueError("truncated reference wire")
            return data
        records = []
        while raw := stream.read(4):
            a = take(struct.unpack(">I", raw)[0])
            b = take(struct.unpack(">I", take(4))[0])
            expected = take(32)
            if hashlib.blake2s(a+b).digest() != expected:
                raise ValueError("reference transcript digest mismatch")
            if (len(a), len(b)) in {(25,185454), (25,234994), (58,185454), (58,234994)}:
                records.append((a,b))
        if len(records) != 4:
            raise ValueError("expected four real class digests")
        return records


def test(runners, wire):
    rng = random.Random(7693)
    data = bytearray()
    expected = bytearray()
    count = 0
    def add(pairs):
        nonlocal count
        for lane, (a,b) in enumerate(pairs):
            for side, part in enumerate((a,b)):
                alignment = (count+lane*5+side*3) % 16
                data.extend(struct.pack(">BI", alignment, len(part)))
                data.extend(part)
            expected.extend(hashlib.blake2s(a+b).digest())
        count += 1

    def split(length, cut):
        message = rng.randbytes(length)
        return message[:cut],message[cut:]
    edges = [0,1,2,3,31,32,33,62,63,64,65,66,126,127,128,129,130,191,192,193,255,256,257,4095,4096,4097]
    for i,n in enumerate(edges):
        for k in range(16):
            lens = [n,edges[(i+1)%len(edges)],edges[(i+k)%len(edges)],n]
            add([split(size, (0,size,min(size,63),min(size,64),rng.randrange(size+1))[(k+l)%5])
                 for l,size in enumerate(lens)])
    for _ in range(300):
        lens = [rng.randrange(10000) for _ in range(4)]
        add([split(size,rng.randrange(size+1)) for size in lens])
    pairs = real_records(wire)
    for shift in range(4):
        add(pairs[shift:]+pairs[:shift])
    for runner in runners:
        out = subprocess.run([runner], input=data, stdout=subprocess.PIPE, check=True)
        if out.stdout != expected:
            raise ValueError(f"independent BLAKE2s digest mismatch in {runner}")
        print(f"{runner.name}: {count} four-message batches, {4*count} standard digests matched")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("records", type=Path)
    parser.add_argument("runners", type=Path, nargs="+")
    args = parser.parse_args()
    test(args.runners, args.records)

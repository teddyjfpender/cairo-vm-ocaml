"""Translate the projected preimages to an untrusted depth-first disclosure tape."""
import argparse
from pathlib import Path


def encode(table, statement):
    i = 4
    nodes = {}
    body = None
    for _ in range(int.from_bytes(table[:4], "big")):
        size = int.from_bytes(table[i:i+4], "big")
        data = table[i+4:i+4+size]
        digest = table[i+4+size:i+36+size]
        i += 36+size
        if data.startswith(b"PSTC/H/v1\0"):
            nodes[data[25:58], digest] = data
        elif digest == statement[46:78]:
            body = data
    assert i == len(table) and body is not None
    buf = bytearray(len(body).to_bytes(4, "big") + body)

    rows = {}
    side = 0
    leaf_count = 0

    def walk(kind, owner, expected):
        nonlocal leaf_count
        m = nodes.get((bytes([kind])+owner, expected))
        if m is None:
            buf.append(255)
            return
        op = m[24]
        p = m[62:]
        buf.extend(bytes([op]) + len(p).to_bytes(2, "big") + p)
        if op in (3,4):
            row = rows.setdefault((kind, owner, p[:32]), [255,255,[]])
            row[side] = leaf_count
            leaf_count += 1
        if op == 1:
            walk(kind, owner, p[2:34])
            walk(kind, owner, p[34:66])
        elif op == 2:
            walk(kind, owner, p[-32:])
        elif op == 4:
            walk(1, p[:32], p[96:128])
    for side,root in enumerate([statement[14:46], statement[78:110]]):
        leaf_count = 0
        m = nodes[b"\x04"+bytes(32), root]
        buf.extend(m[62:])
        walk(2, bytes(32), m[62:94])
    for i in range((len(body)-20)//97):
        r = body[20+i*97:117+i*97]
        target = (1,r[1:33],r[33:65]) if r[0]==1 else (2,bytes(32),r[1:33])
        rows.setdefault(target,[255,255,[]])[2].append(i)
    prime = 2**251+17*2**192+1
    def order(item):
        kind,owner,k = item[0]
        return (kind,int.from_bytes(owner,"big")%prime,owner[-1],int.from_bytes(k,"big")%prime,k[-1])
    for _,(old,new,writes) in sorted(rows.items(),key=order):
        buf.extend([old,new,len(writes),*writes])
    return buf


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for key in ["table", "statement", "output"]:
        cli.add_argument(key, type=Path)
    a = cli.parse_args()
    a.output.write_bytes(encode(a.table.read_bytes(), a.statement.read_bytes()))

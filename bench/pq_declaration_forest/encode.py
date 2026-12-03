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

    writes = []
    cursor = 20
    for _ in range(int.from_bytes(body[16:20], "big")):
        start = cursor
        tag = body[cursor]
        cursor += 33
        if tag in (1,2): cursor += 64
        elif tag == 3:
            for _ in range(2):
                n = int.from_bytes(body[cursor:cursor+4],"big")
                cursor += 4+n
        else: raise ValueError("unsupported write")
        writes.append(body[start:cursor])
    assert cursor == len(body)
    def inspect(kind,owner,digest,depth,path,parent,tree):
        position=(kind,owner,depth,path)
        tree[position]=(digest,parent)
        msg=nodes.get((bytes([kind])+owner,digest))
        if msg is None: return
        op=msg[24]; p=msg[62:]
        if op==1:
            for branch in range(2):
                inspect(kind,owner,p[2+32*branch:34+32*branch],depth+1,2*path+branch,1,tree)
        elif op==2:
            bits=int.from_bytes(p[2:4],"big")
            value=int.from_bytes(p[4:-32],"big") >> ((-bits)%8)
            inspect(kind,owner,p[-32:],depth+bits,(path<<bits)+value,2,tree)
        elif op==4:
            inspect(1,p[:32],p[96:128],0,0,6,tree)
    forests=[]
    for root in (statement[14:46],statement[78:110]):
        tree={}
        inspect(2,bytes(32),nodes[b"\x04"+bytes(32),root][62:94],0,0,6,tree)
        inspect(3,bytes(32),nodes[b"\x04"+bytes(32),root][94:126],0,0,6,tree)
        forests.append(tree)
    close=set()
    for (kind,owner,depth,path),(digest,parent) in forests[0].items():
        pos=(kind,owner,depth,path)
        if pos not in forests[1]: continue
        other,later=forests[1][pos]
        if digest != other or (later==2 and parent!=2) or (later==1 and parent not in (1,2)): continue
        # Keep storage roots open when the surrounding contract needs its nonempty check.
        if kind==1 and depth==0: continue
        touched=(r[33:65] if kind==1 else r[1:33] for r in writes
                 if (kind==2 and r[0] in (1,2)) or (kind==3 and r[0]==3) or
                 (kind==1 and r[0]==1 and r[1:33]==owner))
        if not any(int.from_bytes(k,"big")>>(256-depth)==path for k in touched):
            close.add(pos)

    def walk(kind, owner, expected, depth=0, path=0):
        nonlocal leaf_count
        m = nodes.get((bytes([kind])+owner, expected))
        if m is None or (kind,owner,depth,path) in close:
            buf.append(255)
            return
        op = m[24]
        p = m[62:]
        buf.extend(bytes([op]) + len(p).to_bytes(4, "big") + p)
        if op in (3,4,5):
            row = rows.setdefault((kind, owner, p[:32]), [255,255,[]])
            row[side] = leaf_count
            leaf_count += 1
        if op == 1:
            walk(kind, owner, p[2:34],depth+1,2*path)
            walk(kind, owner, p[34:66],depth+1,2*path+1)
        elif op == 2:
            bits=int.from_bytes(p[2:4],"big")
            val=int.from_bytes(p[4:-32],"big") >> ((-bits)%8)
            walk(kind, owner, p[-32:],depth+bits,(path<<bits)+val)
        elif op == 4:
            walk(1, p[:32], p[96:128])
    for side,root in enumerate([statement[14:46], statement[78:110]]):
        leaf_count = 0
        m = nodes[b"\x04"+bytes(32), root]
        buf.extend((64).to_bytes(4,"big") + m[62:])
        walk(2, bytes(32), m[62:94])
        walk(3, bytes(32), m[94:126])
    for i,r in enumerate(writes):
        target = (1,r[1:33],r[33:65]) if r[0]==1 else (r[0],bytes(32),r[1:33])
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

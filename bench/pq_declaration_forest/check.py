"""Rehash changed artifacts, class leaves, ancestors, and the outside statement independently."""
import argparse
import hashlib
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import blake3
from encode import encode

ZERO = bytes(32)
CLASSES = b"\x03" + ZERO
STATE = b"\x04" + ZERO


def load(wire):
    p = 4
    result = {}
    for _ in range(int.from_bytes(wire[:4], "big")):
        n = int.from_bytes(wire[p:p+4], "big")
        result[wire[p+4:p+4+n]] = wire[p+4+n:p+36+n]
        p += 36+n
    assert p == len(wire)
    return result


def pack(records):
    return len(records).to_bytes(4, "big") + b"".join(
        len(k).to_bytes(4,"big") + k + v for k,v in sorted(records.items()))


class Case:
    def __init__(self, table, statement, digest):
        self.entries = load(table)
        self.hash = digest
        assert all(self.hash(k) == v for k,v in self.entries.items())
        self.nodes = {(k[25:58],v): k for k,v in self.entries.items() if k.startswith(b"PSTC/H/v1\0")}
        self.public = statement
        self.body = next(k for k,v in self.entries.items() if v == statement[46:78])

    def change(self, role, artifact, mutate, *, change_body=True, change_leaf=True, alter_key=False):
        body = bytearray(self.body)
        p = 20
        found = False
        for _ in range(int.from_bytes(body[16:20],"big")):
            tag = body[p]
            key_offset = p+1
            p += 33
            if tag in (1,2):
                p += 64
                continue
            assert tag == 3
            data = []
            for _ in range(2):
                n = int.from_bytes(body[p:p+4],"big")
                data.append((p+4,n))
                p += 4+n
            if (data[0][1] == 38) != (role == "alias"):
                continue
            found = True
            key = bytes(body[key_offset:key_offset+32])
            off,n = data[artifact]
            changed = mutate(bytes(body[off:off+n]))
            assert len(changed) == n
            if change_body:
                if alter_key: body[key_offset] ^= 1
                else: body[off:off+n] = changed
        assert found and p == len(body)
        entries = dict(self.entries)
        def add(msg):
            digest = self.hash(msg)
            entries[msg] = digest
            return digest
        def frame(msg, payload):
            return add(msg[:58] + len(payload).to_bytes(4,"big") + payload)
        def class_node(digest):
            msg = self.nodes.get((CLASSES,digest))
            if msg is None: return digest
            op = msg[24]
            payload = bytearray(msg[62:])
            if op == 1:
                for start in (2,34):
                    payload[start:start+32] = class_node(bytes(payload[start:start+32]))
            elif op == 2:
                payload[-32:] = class_node(bytes(payload[-32:]))
            elif op == 5 and payload[:32] == key and change_leaf:
                if alter_key: payload[0] ^= 1
                else:
                    start = 32 + artifact*32
                    previous = self.nodes[CLASSES,bytes(payload[start:start+32])]
                    payload[start:start+32] = frame(previous,changed)
            return frame(msg,payload)
        state = self.nodes[STATE,self.public[78:]]
        new = frame(state,state[62:94] + class_node(state[94:]))
        public = self.public[:46] + add(bytes(body)) + new
        return encode(pack(entries),public),public


def run(args,suite,tmp):
    h = hashlib.blake2s if suite == "blake2s" else blake3.blake3
    case = Case((args.data / f"{suite}.table").read_bytes(),
                (args.data / f"{suite}.output").read_bytes(),lambda m:h(m).digest())
    good = (args.data / f"{suite}.forest").read_bytes()
    def check(tape, expected, accept, name):
        (tmp/"private").write_bytes(tape)
        (tmp/"public").write_bytes(expected)
        result = subprocess.run([args.runner,args.data/f"{suite}-full/program.json",tmp/"private",
                                  tmp/"public","100000","/dev/null"],capture_output=True)
        if (result.returncode == 0) != accept:
            raise ValueError((name,result.stdout,result.stderr))
    check(good,case.public,True,"baseline")
    negatives=0
    for role in ("primary","alias"):
        for index in (0,1):
            for body,leaf in ((True,False),(False,True),(True,True)):
                for location in ([0,-1] if role=="alias" else [-1]):
                    def mutate(data):
                        b=bytearray(data);b[location]^=1;return bytes(b)
                    tape,pub=case.change(role,index,mutate,change_body=body,change_leaf=leaf)
                    check(tape,pub,False,(role,index,body,leaf,location))
                    negatives+=1
        tape,pub=case.change(role,0,lambda x:x,alter_key=True)
        check(tape,pub,False,"wrong class key and rehashed leaf/root/body");negatives+=1
    records = []
    cursor = 20
    for _ in range(int.from_bytes(case.body[16:20], "big")):
        start=cursor
        op=case.body[cursor]
        cursor+=33
        if op in (1,2):
            cursor+=64
        else:
            for _ in range(2):
                cursor+=4+int.from_bytes(case.body[cursor:cursor+4],"big")
        records.append(case.body[start:cursor])
    tail=good[4+len(case.body):]
    def body_case(items,name):
        nonlocal negatives
        body=case.body[:16]+len(items).to_bytes(4,"big")+b"".join(items)
        outside=case.public[:46]+case.hash(body)+case.public[78:]
        check(len(body).to_bytes(4,"big")+body+tail,outside,False,name)
        negatives+=1
    nonclass=[r for r in records if r[0]!=3]
    primary=next(r for r in records if r[0]==3 and int.from_bytes(r[33:37],"big")>38)
    alias=next(r for r in records if r[0]==3 and int.from_bytes(r[33:37],"big")==38)
    for items,name in [
        ([primary],"missing alias"),([alias],"missing primary"),([primary,primary],"duplicate source"),
        ([alias,alias],"duplicate alias"),([primary,alias,alias],"extra row"),
        ([primary,alias[:-1]],"truncated class artifact"),
        ([primary[:33]+(524289).to_bytes(4,"big")+primary[37:],alias],"oversized source"),
        ([primary,bytes([4])+alias[1:33]],"removal instead of alias"),
    ]: body_case(nonclass+items,name)
    for tape,name in [(good+b"\x00","trailing tape"),(good[:-1],"truncated tape"),
                      (bytes.fromhex("00fffffe")+good[4:],"oversized declared body")]:
        check(tape,case.public,False,name);negatives+=1
    for off in (7,14,46,78,109):
        changed=bytearray(case.public);changed[off]^=1
        check(good,changed,False,"external statement");negatives+=1
    print(f"{suite}: one valid statement and {negatives} negative checks")


if __name__ == "__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    for n in ("data","runner"):cli.add_argument(n,type=Path)
    args=cli.parse_args()
    with TemporaryDirectory() as t:
        for suite in ("blake2s","blake3"):run(args,suite,Path(t))

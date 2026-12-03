"""Exercise checked state semantics with independently rehashed, peer-controlled witnesses."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import tempfile

from encode import encode

PRIME = 2**251 + 17*2**192 + 1
ZERO = bytes(32)


def records(data):
    pos = 4
    result = {}
    for _ in range(int.from_bytes(data[:4], "big")):
        n = int.from_bytes(data[pos:pos+4], "big")
        msg = data[pos+4:pos+4+n]
        result[msg] = data[pos+4+n:pos+36+n]
        pos += 36+n
    assert pos == len(data)
    return result


def wire(messages):
    return len(messages).to_bytes(4, "big") + b"".join(
        len(m).to_bytes(4, "big") + m + d for m,d in sorted(messages.items()))


def join_groups(tape):
    pos = 4 + int.from_bytes(tape[:4], "big")
    def skip():
        nonlocal pos
        op=tape[pos];pos+=1
        if op==255: return
        n=int.from_bytes(tape[pos:pos+4],"big")
        pos+=4+n
        for _ in range({1:2,2:1,4:1}.get(op,0)): skip()
    for _ in range(2):
        pos+=68
        skip()
    prefix=tape[:pos];groups=[]
    while pos<len(tape):
        n=tape[pos+2]
        groups.append(bytearray(tape[pos:pos+3+n]))
        pos+=3+n
    assert pos==len(tape)
    return prefix,groups


def invalid_joins(tape):
    prefix,groups=join_groups(tape)
    def flat(g):return prefix+b"".join(g)
    yield "duplicate identity group",flat([groups[0],*groups])
    yield "descending identity groups",flat([groups[1],groups[0],*groups[2:]])
    yield "missing private group",flat(groups[:-1])
    for col in (0,1):
        changed=[r.copy() for r in groups]
        idx=[i for i,r in enumerate(changed) if r[col]!=255]
        if len(idx)>=2:
            changed[idx[1]][col]=changed[idx[0]][col]
            yield "reused " + ("old" if col==0 else "new") + " leaf index",flat(changed)
        changed[idx[0]][col]=254
        yield "out of bounds " + ("old" if col==0 else "new") + " leaf index",flat(changed)
    changed=[r.copy() for r in groups]
    selected=[r for r in changed if r[2]]
    if len(selected)>=2:
        selected[1][3]=selected[0][3]
        yield "reused original write index",flat(changed)
    changed=[r.copy() for r in groups]
    selected=next(r for r in changed if r[2])
    selected[3]=254
    yield "out of bounds write index",flat(changed)


class Fixture:
    def __init__(self, data, statement, h):
        self.messages = records(data)
        self.statement = statement
        self.h = lambda m: h(m).digest()
        assert all(self.h(m) == digest for m,digest in self.messages.items())
        self.nodes = {(m[25:58],digest):m for m,digest in self.messages.items() if m.startswith(b"PSTC/H/v1\0")}
        self.body = next(m for m,digest in self.messages.items() if digest == statement[46:78])
        self.table = data

    def body_case(self, body):
        msg = {**self.messages,body:self.h(body)}
        statement = self.statement[:46] + self.h(body) + self.statement[78:]
        return encode(wire(msg),statement),statement

    def tree_case(self, label):
        generated = self.messages.copy()
        applied = False

        def frame(old, new):
            m = old[:58] + len(new).to_bytes(4,"big") + new
            d = self.h(m)
            generated[m] = d
            return d

        def walk(ctx,d):
            nonlocal applied
            m = self.nodes.get((ctx,d))
            if m is None:
                if label == "opaque digest substitution" and not applied:
                    applied=True
                    return bytes([d[0]^1])+d[1:]
                return d
            op=m[24];p=bytearray(m[62:])
            if not applied:
                if op == 3 and label in ("wrong storage value","zero storage leaf","leaf path key","field alias"):
                    if label == "wrong storage value": p[-1]^=1
                    elif label == "zero storage leaf": p[32:64]=ZERO
                    elif label == "leaf path key": p[31]^=1
                    else:
                        old=int.from_bytes(p[:32],"big")
                        other=old-PRIME if old>=PRIME else old+PRIME
                        p[:32]=other.to_bytes(32,"big")
                    applied=True
                    return frame(m,p)
                if op == 4 and label == "changed metadata":
                    p[63]^=1;applied=True
                    return frame(m,p)
                if op == 1 and label == "swapped child positions":
                    p[2:34],p[34:66]=p[34:66],p[2:34];applied=True
                    return frame(m,p)
                if op == 2 and label in ("wrong edge depth","nonzero edge padding","adjacent edges"):
                    bits=int.from_bytes(p[2:4],"big")
                    if label == "wrong edge depth": p[1]^=1
                    elif label == "nonzero edge padding" and bits%8: p[-33]|=1
                    elif label == "adjacent edges" and bits>=2:
                        path=int.from_bytes(p[4:-32],"big") >> (-bits%8)
                        remaining=int.from_bytes(p[:2],"big")
                        def edge(rem,l,v,child):
                            raw=(v << (-l%8)).to_bytes((l+7)//8,"big")
                            return rem.to_bytes(2,"big")+l.to_bytes(2,"big")+raw+child
                        child=frame(m,edge(remaining-1,bits-1,path%2**(bits-1),p[-32:]))
                        p=edge(remaining,1,path>>(bits-1),child)
                    else: pass
                    if bytes(p)!=m[62:]:
                        applied=True
                        return frame(m,p)

            if op==1:
                p[2:34]=walk(ctx,bytes(p[2:34]))
                p[34:66]=walk(ctx,bytes(p[34:66]))
            elif op==2:
                p[-32:]=walk(ctx,bytes(p[-32:]))
            elif op==4:
                p[96:128]=walk(b"\x01"+bytes(p[:32]),bytes(p[96:128]))
            return frame(m,p)

        state=self.nodes[(b"\x04"+ZERO,self.statement[78:])]
        contract=walk(b"\x02"+ZERO,state[62:94])
        classes=state[94:]
        if label=="changed classes root":
            classes=classes[:-1]+bytes([classes[-1]^1]);applied=True
        if not applied: raise ValueError(f"mutation did not apply: {label}")
        statement=self.statement[:78]+frame(state,contract+classes)
        table=wire(generated)
        return encode(table,statement),statement


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("work",type=Path)
    ap.add_argument("vm",type=Path)
    args=ap.parse_args()
    from blake3 import blake3
    passed=0
    with tempfile.TemporaryDirectory() as tmp:
        tmp=Path(tmp); inp=tmp/"tape"; out=tmp/"statement"
        for name,hashfun in [("blake2s",hashlib.blake2s),("blake3",blake3)]:
            prog=args.work/name/"program.json"
            def run(label,tape,statement,mode):
                nonlocal passed
                inp.write_bytes(tape);out.write_bytes(statement)
                res=subprocess.run([args.vm,prog,inp,out,"1000000"],text=True,capture_output=True)
                if mode=="accept": ok=res.returncode==0
                elif mode=="anchor":ok=res.returncode!=0 and "public statement mismatch" in res.stderr
                else: ok=res.returncode!=0 and "Cairovm__Errors.Vm_error" in res.stderr
                if not ok: raise ValueError(f"{name} {label}: expected {mode}, got {res.stdout}{res.stderr}")
                passed+=1
                print(name, label, mode)
            for case in ("transfer","deletion"):
                f=Fixture((args.work/f"{case}-{name}.projected").read_bytes(),
                          (args.work/f"{case}-{name}.output").read_bytes(), hashfun)
                tape=encode(f.table,f.statement)
                run(case,tape,f.statement,"accept")
                for label,changed in invalid_joins(tape):
                    run(case+" "+label,changed,f.statement,"reject")
                for i in (0,14,46,78):
                    bad=bytearray(f.statement);bad[i]^=1
                    run(f"{case} public byte {i}",tape,bad,"anchor")
                run(f"{case} trailing input",tape+b"\0",f.statement,"reject")
                run(f"{case} truncated permutation",tape[:-1],f.statement,"reject")
                for mod in ["wrong storage value","changed metadata","leaf path key","field alias",
                            "wrong edge depth","adjacent edges","changed classes root"]:
                    run(case+" "+mod,*f.tree_case(mod),"reject")
                if case=="transfer":
                    for mod in ["nonzero edge padding","opaque digest substitution","swapped child positions","zero storage leaf"]:
                        run(case+" "+mod,*f.tree_case(mod),"reject")
                    ops=[f.body[i:i+97] for i in range(20,len(f.body),97)]
                    shadow=bytearray(ops[0]);shadow[-1]^=7
                    def ordered(items):
                        return f.body[:16]+len(items).to_bytes(4,"big")+b"".join(items)
                    earlier,alt=f.body_case(ordered([shadow,*ops]))
                    run("overwritten earlier ordered write",earlier,alt,"accept")
                    prefix,groups=join_groups(earlier)
                    repeated=next(r for r in groups if r[2]>1)
                    repeated[3],repeated[4]=repeated[4],repeated[3]
                    run("incorrect write order inside identity group",prefix+b"".join(groups),alt,"reject")
                    owner=bytearray(ops[0]);owner[32]^=1
                    run("unopened changed storage owner",*f.body_case(ordered([*ops,owner])),"reject")
                    run("changed last ordered write",*f.body_case(ordered([*ops,shadow])),"reject")
                    shadow[-32:]=PRIME.to_bytes(32,"big")
                    run("overwritten noncanonical felt",*f.body_case(ordered([shadow,*ops])),"reject")
                    hidden=bytearray(ops[0]);hidden[64]^=1
                    run("unconsumed target",*f.body_case(ordered([*ops,hidden])),"reject")
                    shadow[0]=3
                    run("unsupported operation",*f.body_case(ordered([shadow,*ops])),"reject")
                    run("dropped committed write",*f.body_case(ordered(ops[1:])),"reject")
    print(f"{passed} checks passed")


if __name__=="__main__":main()

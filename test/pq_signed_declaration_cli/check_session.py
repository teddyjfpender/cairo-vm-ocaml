"""Process-level request isolation, immutable pin and fail-closed framing."""
import hashlib
import json
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from frames import start, request, finish


def main(suite, exe, meta, compact, declarations):
    pins=meta[suite]
    public=compact.read(suite+".public")
    program=compact.read(suite+".packed")
    witness=bytearray(compact.read(suite+".template"))
    state=declarations.read(suite+".input")
    for src,dst,n in pins["spans"]:
        witness[dst:dst+n]=state[src:src+n]
    with tempfile.TemporaryDirectory() as tmp:
        path=Path(tmp)/"program"
        path.write_bytes(program)
        pin=pins["program_sha256"]
        budget=50000
        proc=start(exe,path,pin,6,budget)
        # Once ready, the worker must no longer read program bytes from disk.
        path.write_bytes(b"replaced")
        first=request(proc,1,public,witness)
        expected=first["receipt"]
        assert first["status"]=="verified" and expected["public_hex"]==public.hex()
        for index, bad_public, bad_tape in [(2, public[:-1]+bytes([public[-1]^1]),witness),
                                            (3, public,bytes(461)),
                                            (4, public,bytes(witness[:-1]))]:
            assert request(proc,index,bad_public,bad_tape)=={"index":index,"status":"rejected"}
        for index in [5,6]:
            assert request(proc,index,public,witness)=={"index":index,"status":"verified","receipt":expected}
        finish(proc,6,3)
        path.write_bytes(program)
        proc=start(exe,path,pin,64,budget)
        for index in range(1,65):
            assert request(proc,index,public,witness)=={"index":index,"status":"verified","receipt":expected}
        finish(proc,64,0)
        proc=start(exe,path,pin,2,1)
        for index in (1,2):
            assert request(proc,index,public,witness)=={"index":index,"status":"rejected"}
        finish(proc,2,2)
        # Complete, valid decisions may precede a terminal framing failure,
        # but a malformed/truncated stream never receives a completion frame.
        for invalid in (b"", b"\x00\x00", struct.pack(">I",349),struct.pack(">I",2**32-1),
                        struct.pack(">II",350,2),struct.pack(">II",350,1)+bytes(345)):
            proc=start(exe,path,pin,1,budget)
            stdout,_=proc.communicate(invalid,timeout=10)
            assert proc.returncode!=0 and not stdout
        proc=start(exe,path,pin,1,budget)
        assert request(proc,1,public,witness)["status"]=="verified"
        stdout,_=proc.communicate(b"!",timeout=10)
        assert proc.returncode!=0 and not stdout
        for wrong_pin,step,count in [(pin,0,1),(pin,50000001,1),(pin,budget,0),(pin,budget,65),("0"*64,budget,1)]:
            proc=subprocess.run([exe,"--signed-declaration-session",path,wrong_pin,str(step),str(count)],
                                input=b"",capture_output=True,timeout=10)
            assert proc.returncode!=0 and not proc.stdout
        if suite=="blake2s":
            source=compact.read("incomplete.json")
            path.write_bytes(source)
            proc=start(exe,path,hashlib.sha256(source).hexdigest(),1,budget)
            assert request(proc,1,public,witness)=={"index":1,"status":"rejected"}
            finish(proc,1,1)


if __name__=="__main__":
    a,b,meta,examples,state=sys.argv[1:]
    with zipfile.ZipFile(examples) as e, zipfile.ZipFile(state) as s:
        for suite,exe in [("blake2s",a),("blake3",b)]:
            main(suite,Path(exe).resolve(),json.loads(Path(meta).read_text()),e,s)

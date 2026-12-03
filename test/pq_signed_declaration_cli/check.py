"""Test the actual fixed-suite executables against independently retained statements."""
import argparse
import hashlib
import json
import subprocess
import tempfile
import zipfile
from pathlib import Path


def sha(data):
    return hashlib.sha256(data).hexdigest()


def flip(data, *offsets):
    out = bytearray(data)
    for offset in offsets:
        out[offset] ^= 1
    return bytes(out)


def run(args):
    fixtures = json.loads(args.fixtures.read_text())
    with tempfile.TemporaryDirectory() as tmp, zipfile.ZipFile(args.compact) as packed, zipfile.ZipFile(args.declarations) as archive:
        d = Path(tmp)
        for suite in ("blake2s","blake3"):
            verifier = getattr(args,suite).resolve()
            other = "blake2s" if suite == "blake3" else "blake3"
            pins = fixtures[suite]
            public = packed.read(suite+".public")
            state = archive.read(suite+".input")
            assert sha(state) == pins["state_sha256"]
            witness = bytearray(packed.read(suite+".template"))
            for start,target,length in pins["spans"]:
                witness[target:target+length] = state[start:start+length]
            assert sha(witness) == pins["compact_sha256"]
            program = packed.read(suite+".packed")
            assert sha(program) == pins["program_sha256"]

            def call(*, exe=verifier, artifact=program, pin=pins["program_sha256"],
                     tape=witness, statement=public, budget=200000, error=None):
                for name,payload in (("program",artifact),("witness",tape),("public",statement)):
                    (d/name).write_bytes(payload)
                command = [exe,"--signed-declaration",d/"program",pin,d/"witness",d/"public",str(budget)]
                result = subprocess.run(command,capture_output=True,text=True)
                if error is not None:
                    if result.returncode == 0 or result.stdout or error not in result.stderr:
                        raise AssertionError((error,result.returncode,result.stdout,result.stderr))
                    return
                result.check_returncode()
                expected = {"witness_format":"signed-declaration","program_sha256":pin,
                            "layout":"perseverance_"+suite+"_envelope","public_bytes":346,
                            "public_hex":statement.hex(),"statement_sha256":sha(statement),
                            "steps":35248 if suite=="blake2s" else 32580}
                assert json.loads(result.stdout) == expected

            call()
            call(pin="0"*64,error="SHA-256 mismatch")
            call(artifact=flip(program,len(program)-1),error="SHA-256 mismatch")
            call(exe=getattr(args,other).resolve(),error="this fixed suite")
            other_program = packed.read(other+".packed")
            call(artifact=other_program,pin=sha(other_program),error="program builtins")
            call(budget=1,error="step limit exhausted")
            call(tape=witness[:460],error="header too short")
            call(tape=bytes(461+1048576+1),error="input too large")
            call(statement=public[:-1],error="this fixed suite")
            call(statement=public+b"\0",error="input too large")
            for offset in (142,252):
                call(statement=flip(public,offset),error="different suites")
            for offset in (62,266,188,314):
                call(statement=flip(public,offset),error="join disagrees")
            for offsets in ((110,), (156,), (220,), (62,266), (188,314)):
                call(statement=flip(public,*offsets),error="statement mismatch")
            call(tape=flip(witness,461),error="Vm_error")
            if suite=="blake2s":
                corrupt = packed.read("incomplete.json")
                call(artifact=corrupt,pin=sha(corrupt),error="Incomplete byte hash instance 0")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("blake2s","blake3","fixtures","compact","declarations"):
        cli.add_argument(name,type=Path)
    run(cli.parse_args())

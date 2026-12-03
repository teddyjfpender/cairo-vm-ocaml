"""PSDV/1 test and benchmark client for an explicitly bounded local subprocess."""
import json
import struct
import subprocess


def frame(index, public, tape):
    return struct.pack(">II", 350+len(tape), index)+public+tape


def receive(stream):
    header = stream.read(4)
    if len(header) != 4:
        raise ValueError("truncated response header")
    length = struct.unpack(">I", header)[0]
    if not 1 <= length <= 2048:
        raise ValueError("response outside bound")
    body = stream.read(length)
    if len(body) != length:
        raise ValueError("truncated response")
    return json.loads(body)


def start(exe, program, pin, count, budget):
    proc = subprocess.Popen([exe,"--signed-declaration-session",program,pin,str(budget),str(count)],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    ready = receive(proc.stdout)
    if (ready.get("protocol") != "PSDV/1" or ready.get("status") != "ready"
            or ready.get("program_sha256") != pin or ready.get("requests") != count
            or ready.get("max_steps") != budget):
        raise ValueError("unexpected verifier readiness frame")
    return proc


def request(proc, index, public, tape):
    proc.stdin.write(frame(index,public,tape))
    proc.stdin.flush()
    reply = receive(proc.stdout)
    if reply.get("index") != index:
        raise ValueError("unexpected response ordinal")
    return reply


def finish(proc, count, rejected):
    proc.stdin.close()
    if receive(proc.stdout) != {"status":"complete","requests":count,"rejected":rejected}:
        raise ValueError("incomplete verification sequence")
    if proc.stdout.read(1) or proc.wait(timeout=10) != 0:
        raise ValueError("verifier did not finish cleanly")

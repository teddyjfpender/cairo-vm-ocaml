"""Test pure SHA2-128s over matched full-width wallet Invoke messages on both Blakenets."""
import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("wallet", type=Path, help="Perseverance directory containing sdk.py")
parser.add_argument("fixture", type=Path, help="built bench/slh_sha2/fixture.exe")
parser.add_argument("--openssl", default="openssl")
args = parser.parse_args()
sys.path.insert(0, str(args.wallet.resolve()))
import sdk

def run(*argv):
    return subprocess.run([args.openssl, *argv], check=True, capture_output=True)

with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    key = folder / "key.pem"
    public = folder / "run.pub.der"
    msg = folder / "run.msg.bin"
    signature = folder / "run.sig.bin"
    run("genpkey", "-algorithm", "SLH-DSA-SHA2-128s", "-out", key)
    run("pkey", "-in", key, "-pubout", "-outform", "DER", "-out", public)
    env = sdk.Envelope(bytes(48), 23, 0, ((2, 31), (4, 11), (8, 23)), 0, [])
    digests = [sdk.sign_invoke(suite, env, [], [1, 1110, 5]) for suite in ("blake2s", "blake3")]
    for index, suite in enumerate(("blake2s", "blake3")):
        msg.write_bytes(digests[index])
        run("pkeyutl", "-sign", "-rawin", "-inkey", key, "-in", msg, "-out", signature)
        run("pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER", "-inkey",
            public, "-in", msg, "-sigfile", signature)
        command = [args.fixture.resolve(), folder, "native"]
        result = subprocess.run(command, check=True, capture_output=True, text=True)
        print(suite, result.stdout.strip())
        for changed in (digests[1-index], bytes([digests[index][0] ^ 0x80]) + digests[index][1:]):
            msg.write_bytes(changed)
            failure = subprocess.run(command, capture_output=True, text=True)
            if failure.returncode == 0 or "fixture signature rejected" not in failure.stderr:
                raise RuntimeError("expected rejection of altered Invoke digest")

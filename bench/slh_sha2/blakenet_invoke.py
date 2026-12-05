"""Test pure SHA2-128s over matched full-width wallet Invoke messages on both Blakenets."""
import argparse
import hashlib
import subprocess
import sys
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("wallet", type=Path, help="Perseverance directory containing sdk.py")
parser.add_argument("fixture", type=Path, help="built bench/slh_sha2/fixture.exe")
parser.add_argument("--openssl", default="openssl")
parser.add_argument("--signed-fixtures", type=Path,
                    help="directory containing the two signed wallet Invoke fixtures and wallet-public.bin")
parser.add_argument("--checked-program", type=Path,
                    help="compiled Cairo program for the checked-combined VM layout")
args = parser.parse_args()
sys.path.insert(0, str(args.wallet.resolve()))
import sdk

def run(*argv):
    return subprocess.run([args.openssl, *argv], check=True, capture_output=True)

def compression_profile(fixture, folder):
    # The records runner reconstructs the public root before exiting successfully.
    trace = subprocess.run([fixture.resolve(), folder, "records"], check=True,
                           capture_output=True, text=True).stdout.splitlines()
    lengths = []
    rows = 0
    for line in trace:
        if line.startswith("chain "):
            _, layer, chain, digit = line.split()
            if (int(layer), int(chain)) != divmod(len(lengths), 35):
                raise ValueError("unexpected WOTS chain order")
            if not 0 <= int(digit) <= 15:
                raise ValueError("invalid WOTS digit")
            lengths.append(15 - int(digit))
        else:
            if len(bytes.fromhex(line)) != 128:
                raise ValueError("invalid compression record")
            rows += 1
    if len(lengths) != 7 * 35 or rows != sum(lengths):
        raise ValueError("incomplete WOTS trace")
    # Seed and message setup, FORS leaves/paths/root list, then seven XMSS
    # layers, each with a ten-block endpoint list and nine path blocks.
    fixed = 1 + 4 + 14 * 13 + 4 + 7 * (10 + 9)
    return rows, fixed, [lengths[i:i+35] for i in range(0, len(lengths), 35)]


def check_digest(folder, suite, digest, other):
    msg = folder / "run.msg.bin"
    msg.write_bytes(digest)
    wots, fixed, layers = compression_profile(args.fixture, folder)
    print(f"{suite} SHA-256 blocks: WOTS chains={wots}, other={fixed}, total={wots+fixed}, layers={list(map(sum, layers))}")
    # Model lockstep batches within one layer. A batch runs until its longest
    # chain finishes. Sorting is possible once the layer input is known.
    for width in (4, 8):
        def rounds(layer):
            return sum(max(layer[i:i+width]) for i in range(0, len(layer), width))
        ordered = sum(map(rounds, layers))
        grouped = sum(rounds(sorted(layer, reverse=True)) for layer in layers)
        print(f"{suite} {width}-lane WOTS rounds (model): wire order={ordered}, length grouped={grouped}")
    modes = [("original",), ("native",)]
    if args.checked_program:
        modes.append(("checked-combined", args.checked_program.resolve()))
    public = folder / "run.pub.der"
    signature = folder / "run.sig.bin"
    for mode in modes:
        command = [args.fixture.resolve(), folder, *mode]
        result = subprocess.run(command, check=True, capture_output=True, text=True)
        print(suite, mode[0], result.stdout.strip())
        for path, index in ((msg, 0), (public, -32), (public, -1), (signature, -1)):
            original = path.read_bytes()
            altered = bytearray(original)
            altered[index] ^= 0x80
            mutations = (other, altered) if path == msg else (altered,)
            try:
                for changed in mutations:
                    path.write_bytes(changed)
                    failure = subprocess.run(command, capture_output=True, text=True)
                    if failure.returncode == 0 or "fixture signature rejected" not in failure.stderr:
                        raise RuntimeError(f"{suite} {mode[0]} failed rejection check for {path.name}")
            finally:
                path.write_bytes(original)


with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    key = folder / "key.pem"
    public = folder / "run.pub.der"
    msg = folder / "run.msg.bin"
    signature = folder / "run.sig.bin"
    if args.signed_fixtures:
        from slh_wallet import SPKI_PREFIX, TAG
        from blake3 import blake3

        public.write_bytes(SPKI_PREFIX + sdk.fixed((args.signed_fixtures / "wallet-public.bin").read_bytes(), 32))
        frames = {}
        digests = {}
        for suite in ("blake2s", "blake3"):
            frame = (args.signed_fixtures / f"{suite}-invoke.bin").read_bytes()
            if frame[-7870:-7856] != sdk.uint(7862, 8) + TAG:
                raise ValueError("invalid tagged wallet fixture")
            frames[suite] = frame
            digests[suite] = (blake3 if suite == "blake3" else hashlib.blake2s)(frame[:-7870]).digest()
        for suite, other in (("blake2s", "blake3"), ("blake3", "blake2s")):
            signature.write_bytes(frames[suite][-7856:])
            check_digest(folder, suite, digests[suite], digests[other])
        sys.exit(0)
    run("genpkey", "-algorithm", "SLH-DSA-SHA2-128s", "-out", key)
    run("pkey", "-in", key, "-pubout", "-outform", "DER", "-out", public)
    env = sdk.Envelope(bytes(48), 23, 0, ((2, 31), (4, 11), (8, 23)), 0, [])
    digests = [sdk.sign_invoke(suite, env, [], [1, 1110, 5]) for suite in ("blake2s", "blake3")]
    for index, suite in enumerate(("blake2s", "blake3")):
        msg.write_bytes(digests[index])
        run("pkeyutl", "-sign", "-rawin", "-inkey", key, "-in", msg, "-out", signature)
        run("pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER", "-inkey",
            public, "-in", msg, "-sigfile", signature)
        check_digest(folder, suite, digests[index], digests[1-index])

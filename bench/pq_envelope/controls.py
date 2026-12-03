"""Run signed wallet controls using the independent Python hash implementations."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

from blake3 import blake3
from cryptography.hazmat.primitives.asymmetric import ec


def check(suite, program, audit, repo):
    sys.path.insert(0, str(repo / "apps/wallet/perseverance"))
    import sdk
    import p256_wallet as wallet

    h = blake3 if suite == "blake3" else hashlib.blake2s
    gen = bytes(range(48))
    key = ec.derive_private_key(7, ec.SECP256R1())
    pub = key.public_key().public_numbers()
    args = [v for part in (pub.x, pub.y) for v in (part % 2**128, part >> 128)]
    account = b"account"
    source = sdk.class_id(suite, account)
    sender = sdk.deploy_address(suite, 0, source, 1, args)
    env = sdk.Envelope(gen, sender, 0, ((1, 2),) * 3, 0, [])
    invoke = wallet.signed_invoke(suite, env, [1, 2, 3], key)
    deploy = wallet.signed_deploy(suite, env, account, 1, key)
    declare = wallet.signed_declare(suite, env, b"class", b"casm", key)
    desc = invoke[6:20]

    def test(records, directory, *, surplus=False):
        envelope = (b"PVBL\x00\x01" + desc + gen + len(records).to_bytes(4, "big")
                    + b"".join(len(r).to_bytes(4, "big") + r for r in records))
        root = h(b"PQ/TXS/EMPTY/v1\x00" + desc).digest()
        for i, record in enumerate(records):
            signed = record[10:381] if record.startswith(b"PVDC\x00\x01") else record
            txid = h(signed[:-78]).digest()
            root = h(b"PQ/TXS/STEP/v1\x00" + root + i.to_bytes(8, "big") + b"\x01" + txid).digest()
        expected = desc + gen + hashlib.sha3_384(b"L1PQ/v1/payload\x00" + envelope).digest() + root
        input_path, output_path = directory / "input", directory / "expected"
        input_path.write_bytes(envelope + (b"\x00" if surplus else b""))
        output_path.write_bytes(expected)
        cmd = [audit, program, input_path, output_path, "200000000"]
        if surplus:
            result = subprocess.run(cmd, capture_output=True, text=True)
            if result.returncode == 0 or "assert" not in result.stderr.lower():
                raise AssertionError("surplus input should fail inside Cairo: " + result.stderr)
        else:
            subprocess.run(cmd, check=True)

    with tempfile.TemporaryDirectory() as folder:
        for records in ([], [invoke], [deploy], [declare], [declare, invoke, deploy, declare]):
            test(records, Path(folder))
        for tail in (0, 1, 102, 103):
            n = (tail - (16 + 72 + 4 + 385)) % 104
            record = wallet.signed_declare(suite, env, bytes(range(n)), b"casm", key)
            test([record], Path(folder))
        test([declare], Path(folder), surplus=True)


if __name__ == "__main__":
    check(sys.argv[1], *map(Path, sys.argv[2:]))

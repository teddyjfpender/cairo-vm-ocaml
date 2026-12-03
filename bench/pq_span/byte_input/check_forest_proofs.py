"""Verify the pinned two-forest fixtures and the proof's binding to the state output."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import zipfile


def load(path):
    return json.loads(path.read_bytes())


def digest(data):
    return hashlib.sha256(data).hexdigest()


def change_claim(receipt, output, destination):
    destination.mkdir()
    changed = bytearray(output)
    changed[-1] ^= 1
    (destination / "changed.output").write_bytes(changed)
    for name in ("expected_statement.json", "proof.json"):
        document = load(receipt / name)
        if name == "proof.json":
            byte = document["claim"]["public_data"]["public_memory"]["output"][-1][1]
        else:
            byte = document["output"][-1]
        if byte[0] != output[-1]:
            raise ValueError("original claim differs from pinned output")
        byte[0] = changed[-1]
        (destination / name).write_text(json.dumps(document, separators=(",", ":")))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for argument in ("pstc_state", "blake2s_program", "blake3_program", "fixtures_dir", "new_output_dir"):
        cli.add_argument(argument, type=Path)
    args = cli.parse_args()
    here = args.fixtures_dir
    reference = load(here / "validation-forest.json")["cases"]
    args.new_output_dir.mkdir()
    env = dict(os.environ, RAYON_NUM_THREADS="2", RUST_MIN_STACK="4194304",
               CAIRO_PROOF_MAX_RSS_BYTES="8589934592", CAIRO_PROOF_MAX_SECONDS="900")
    with zipfile.ZipFile(here / "forest-fixtures.zip") as archive:
        for suite, program in (("blake2s", args.blake2s_program), ("blake3", args.blake3_program)):
            words = b"".join(int(value, 16).to_bytes(32, "big") for value in load(program)["data"])
            for case in ("transfer", "deletion", "funded"):
                name = f"{case}-{suite}"
                pinned = reference[name]
                if digest(words) != pinned["software_program_words_sha256"]:
                    raise ValueError(f"{name} program identity mismatch")
                files = []
                for suffix, pin in (("forest", "private_tape_sha256"), ("output", "public_output_sha256")):
                    data = archive.read(f"{name}.{suffix}")
                    if digest(data) != pinned[pin]:
                        raise ValueError(f"{name} {suffix} identity mismatch")
                    file = args.new_output_dir / f"{name}.{suffix}"
                    file.write_bytes(data)
                    files.append(file)
                receipt = args.new_output_dir / name
                for mode in ("prove", "verify"):
                    subprocess.run([args.pstc_state, mode, program, *files, receipt], check=True, env=env)
                verdict = load(receipt / "fresh_local_verification.json")
                if not all(verdict[k] for k in ("verified", "reference_parameters_bound", "public_program_and_output_bound")):
                    raise ValueError(f"{name} fresh verifier did not bind the proof")
                if case == "transfer":
                    changed = args.new_output_dir / f"changed-{suite}"
                    change_claim(receipt, files[1].read_bytes(), changed)
                    trial = subprocess.run([args.pstc_state, "verify", program, files[0], changed / "changed.output", changed],
                                           capture_output=True, text=True, env=env)
                    if not (trial.returncode and "Proof of work verification failed" in trial.stderr
                            and (changed / "fresh_verify_load_metrics.json").is_file()):
                        raise ValueError(f"{name} changed public claim failed the negative control: {trial.stderr}")
                print(f"{name} verified", flush=True)


if __name__ == "__main__":
    main()

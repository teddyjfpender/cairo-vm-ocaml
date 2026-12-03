"""Time three native hash implementations over one identical domain and declared payload."""
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import statistics
import subprocess
import tempfile

import blake3

TEMPLATE = """%builtins output KIND
from starkware.cairo.common.memcpy import memcpy

func main{output_ptr: felt*, KIND_ptr: felt*}() {
    alloc_locals;
    local input: felt*;
    local input_size;
    %{
        ids.input_size = len(program_input["profiled_state_v1"])
        ids.input = segments.gen_arg(program_input["profiled_state_v1"])
    %}
    tempvar domain: felt* = new (76,49,80,81,47,118,49,47,112,97,121,108,111,97,100,0);
    assert KIND_ptr[0] = cast(domain, felt);
    assert KIND_ptr[1] = 16;
    assert KIND_ptr[2] = cast(input, felt);
    assert KIND_ptr[3] = input_size;
    memcpy(output_ptr,KIND_ptr + 4,WIDTH);
    let output_ptr = output_ptr + WIDTH;
    let KIND_ptr = KIND_ptr + 4 + WIDTH;
    return ();
}
"""


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ("audit", "compiler", "payload"):
        cli.add_argument(name, type=Path)
    args = cli.parse_args()
    payload = args.payload.read_bytes()
    domain = b"L1PQ/v1/payload\0"
    functions = {"sha3_384": hashlib.sha3_384, "blake2s": hashlib.blake2s, "blake3": blake3.blake3}
    samples = {k: [] for k in functions}
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        for kind, function in functions.items():
            digest = function(domain + payload).digest()
            source = root / (kind + ".cairo")
            source.write_text(TEMPLATE.replace("KIND", kind + "_bytes").replace("WIDTH", str(len(digest))))
            subprocess.run([args.compiler, source, "--output", root / (kind + ".json")], check=True)
            (root / (kind + ".out")).write_bytes(digest)
        for order in list(itertools.permutations(functions)) * 6:
            for kind in order:
                result = subprocess.run([args.audit, root / (kind + ".json"), args.payload,
                                         root / (kind + ".out"), "10000"], text=True, capture_output=True, check=True)
                fields = dict(field.split("=", 1) for field in result.stdout.split())
                samples[kind].append(float(fields["elapsed_s"]) * 1000)
    print(json.dumps({"boundary": "VM input load, two-span native hash, digest output, secure finalization",
                      "payload_bytes": len(payload), "payload_sha256": hashlib.sha256(payload).hexdigest(),
                      "audit_sha256": hashlib.sha256(args.audit.read_bytes()).hexdigest(),
                      "order": "six permutations repeated six times", "median_ms": {
                          k: statistics.median(v) for k, v in samples.items()}, "samples_ms": samples}, indent=2))


if __name__ == "__main__":
    main()

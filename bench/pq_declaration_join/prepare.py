"""Build the two-input witness and public bytes from standard, independently accepted audit data."""
import argparse
from pathlib import Path


def write(payload, state, tx_public, state_public, out):
    if len(tx_public) != 142 or len(state_public) != 110 or len(state) < 118:
        raise ValueError("unexpected public or state framing")
    descriptor = tx_public[:14]
    if payload[:6] != b"PVBL\0\1" or payload[6:20] != descriptor or state[:14] != descriptor or state_public[:14] != descriptor:
        raise ValueError("different profiles or payload frame")
    writes_n = int.from_bytes(state[14:18], "big")
    inventory_n = int.from_bytes(state[18:22], "big")
    if len(payload) > 8 << 20 or max(writes_n, inventory_n) > 4 << 20 or len(state) != 118+writes_n+inventory_n:
        raise ValueError("invalid state witness lengths")
    out.mkdir(exist_ok=False)
    raw = len(payload).to_bytes(4, "big") + state[14:18] + payload + state[118:118+writes_n]
    (out/"input").write_bytes(raw)
    (out/"expected").write_bytes(descriptor + tx_public[62:110] + state_public[46:78])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ["payload", "state", "tx_public", "state_public", "out"]:
        parser.add_argument(name, type=Path)
    a = parser.parse_args()
    write(a.payload.read_bytes(), a.state.read_bytes(), a.tx_public.read_bytes(), a.state_public.read_bytes(), a.out)

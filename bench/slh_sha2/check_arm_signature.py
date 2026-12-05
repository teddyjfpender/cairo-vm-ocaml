"""Verify raw SHA2-128s wallet fixtures using the experimental ARM layer kernel."""
import ctypes
from hashlib import sha256
from pathlib import Path
import struct
import sys
from statistics import median
from time import perf_counter_ns

from blake3 import blake3
from hashlib import blake2s

lib = ctypes.CDLL(sys.argv[1])
state_type = ctypes.c_uint32 * 8
lib.arm_wots_seed.argtypes = [ctypes.c_char_p, state_type]
lib.arm_wots_seed.restype = None
lib.arm_wots_endpoints.argtypes = [state_type, *([ctypes.c_char_p] * 3),
                                    ctypes.POINTER(ctypes.c_char), ctypes.c_int]
lib.arm_wots_endpoints.restype = ctypes.c_int


def verify(pk, msg, sig, mode):
    if (len(pk), len(msg), len(sig)) != (32, 32, 7856):
        return False
    seed = pk[:16]
    state = state_type()
    lib.arm_wots_seed(seed, state)
    seeded = sha256(seed + bytes(48))
    def thash(address, nodes):
        ctx = seeded.copy()
        ctx.update(address + nodes)
        return ctx.digest()[:16]

    parts = iter(sig[i:i+16] for i in range(0, len(sig), 16))
    r = next(parts)
    digest = sha256(r + seed + sha256(r + pk + bytes(2) + msg).digest() + bytes(4)).digest()
    tree = int.from_bytes(digest[21:28], 'big') % (1 << 54)
    leaf = int.from_bytes(digest[28:30], 'big') % 512
    def addr(layer, kind, keypair, height, index):
        return struct.pack('>BQ BIII', layer, tree, kind, keypair, height, index)

    def climb(layer, kind, keypair, index, node, height):
        for level in range(1, height+1):
            sibling = next(parts)
            pair = sibling + node if index & 1 else node + sibling
            index >>= 1
            node = thash(addr(layer, kind, keypair, level, index), pair)
        return node

    roots = []
    indices = int.from_bytes(digest[:21], 'big')
    for i in range(14):
        index = i * 4096 + ((indices >> (12*(13-i))) & 4095)
        node = thash(addr(0, 3, leaf, 0, index), next(parts))
        roots.append(climb(0, 3, leaf, index, node, 12))
    node = thash(addr(0, 4, leaf, 0, 0), b''.join(roots))
    for layer in range(7):
        digits = [int(c, 16) for c in node.hex()]
        checksum = sum(15-d for d in digits)
        digits.extend(int(c, 16) for c in f'{checksum:03x}')
        signature = b''.join(next(parts) for _ in range(35))
        endpoints = ctypes.create_string_buffer(560)
        if not lib.arm_wots_endpoints(state, addr(layer, 0, leaf, 0, 0)[:14],
                                      signature, bytes(digits), endpoints, mode):
            return False
        node = thash(addr(layer, 1, leaf, 0, 0), endpoints.raw)
        node = climb(layer, 2, 0, leaf, node, 9)
        tree, leaf = divmod(tree, 512)
    return next(parts, None) is None and node == pk[16:]


fixtures = Path(sys.argv[2])
pk = (fixtures / 'wallet-public.bin').read_bytes()
for suite, hash_fn in [('blake3', blake3), ('blake2s', blake2s)]:
    frame = (fixtures / f'{suite}-invoke.bin').read_bytes()
    msg, sig = hash_fn(frame[:-7870]).digest(), frame[-7856:]
    for mode in (0, 1):
        assert verify(pk, msg, sig, mode)
        for index in (0, 16, 2928, 7855):
            changed = bytearray(sig)
            changed[index] ^= 1
            assert not verify(pk, msg, bytes(changed), mode)
        assert not verify(pk, bytes(32), sig, mode)
    print(suite, 'verified full signature and rejected mutations')
    samples = [[], []]
    for pair in range(42):
        for mode in (pair % 2, 1 - pair % 2):
            start = perf_counter_ns()
            accepted = verify(pk, msg, sig, mode)
            elapsed = perf_counter_ns() - start
            if not accepted:
                raise ValueError("timed signature verification failed")
            if pair >= 2:
                samples[mode].append(elapsed / 1000)
    print(f"{suite} full verifier median us: scalar={median(samples[0]):.1f}, "
          f"grouped={median(samples[1]):.1f}")

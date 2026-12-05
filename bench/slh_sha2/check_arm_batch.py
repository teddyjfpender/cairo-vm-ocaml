"""Check an ARM batch dylib against fixture.exe DIR records on stdin."""
import ctypes
import struct
import sys

Word = ctypes.c_uint32
Block = Word * 16
library = ctypes.CDLL(sys.argv[1])
width = library.arm_chain_width()
kernel = library.arm_chain_batch
kernel.argtypes = [ctypes.POINTER(Word), ctypes.POINTER(Block), ctypes.POINTER(ctypes.c_ubyte)]
kernel.restype = None
layers = [[] for _ in range(7)]
for line in sys.stdin:
    if line.startswith("chain "):
        _, layer, index, digit = line.split()
        chains = layers[int(layer)]
        assert int(index) == len(chains)
        records = []
        chains.append((int(digit), records))
    else:
        records.append(struct.unpack(">32I", bytes.fromhex(line)))

for chains in layers:
    assert len(chains) == 35
    seed = next(records[0][16:24] for _, records in chains if records)
    ordered = sorted(chains, key=lambda item: item[0])
    for start in range(0, 35, width):
        batch = ordered[start:start+width]
        blocks = (Block * width)()
        digits = (ctypes.c_ubyte * width)(*([15] * width))
        expected = []
        for lane, (digit, records) in enumerate(batch):
            assert len(records) == 15 - digit
            digits[lane] = digit
            if records:
                assert all(row[16:24] == seed for row in records)
                blocks[lane][:] = records[0][:16]
                expected.append(struct.pack(">4I", *records[-1][24:28]))
            else:
                blocks[lane][:] = range(16)
                expected.append(struct.pack(">16I", *blocks[lane])[22:38])
        kernel((Word * 8)(*seed), blocks, digits)
        assert [struct.pack(">16I", *blocks[i])[22:38] for i in range(len(batch))] == expected
print("verified all 245 chain endpoints")

# Time native per-layer calls in alternating order. Prepare identical inputs
# before starting either timer, then check endpoints back in signature order.
from statistics import median
from time import perf_counter_ns

layer_kernel = library.arm_chain_layer
layer_kernel.argtypes = [*kernel.argtypes, ctypes.c_int]
layer_kernel.restype = None
inputs = []
for chains in layers:
    seed = next(rows[0][16:24] for _, rows in chains if rows)
    blocks = (Block * 35)()
    expected = []
    for i, (_, rows) in enumerate(chains):
        blocks[i][:] = rows[0][:16] if rows else range(16)
        expected.append(struct.pack(">4I", *rows[-1][24:28]) if rows else
                        struct.pack(">16I", *blocks[i])[22:38])
    inputs.append(((Word * 8)(*seed), blocks, (ctypes.c_ubyte * 35)(*(d for d, _ in chains)), expected))

times = [[], []]
for iteration in range(22):
    for mode in (iteration % 2, 1 - iteration % 2):
        work = [(s, type(b).from_buffer_copy(b), d, e) for s, b, d, e in inputs]
        start = perf_counter_ns()
        for s, b, d, _ in work:
            layer_kernel(s, b, d, mode)
        elapsed = perf_counter_ns() - start
        if iteration:
            times[mode].append(elapsed / 1000)
        for _, b, _, expected in work:
            assert [struct.pack(">16I", *block)[22:38] for block in b] == expected
print(f"{width} lanes, seven WOTS layers median us: scalar={median(times[0]):.1f}, grouped={median(times[1]):.1f}")

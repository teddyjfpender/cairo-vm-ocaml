"""Check an ARM batch dylib against fixture.exe DIR records on stdin."""
import ctypes
import struct
import sys

Word = ctypes.c_uint32
Block = Word * 16
kernel = ctypes.CDLL(sys.argv[1]).arm_chain_batch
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
    for start in range(0, 35, 8):
        batch = ordered[start:start+8]
        blocks = (Block * 8)()
        digits = (ctypes.c_ubyte * 8)(*([15] * 8))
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

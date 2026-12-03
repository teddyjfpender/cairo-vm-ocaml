# Four independent BLAKE2s-256 declaration messages

On the Apple M4 Max, the four hashes in a real declaration took **0.661 ms** with the two-span provider. The existing scalar provider took **0.927 ms** on already concatenated bytes and **0.958 ms** when also allocating and copying each message. Paired speedups were **1.40×** and **1.45×** respectively. Each of 31 trials ran each strategy 25 times with rotated order, and each strategy produced the four pinned digest bytestrings. These are provider execution timings. VM memory validation, Cairo execution, finalization and proof costs require their own measurements. [Samples](paired.json)

| Message | Left input | Right input |
| --- | ---: | ---: |
| PSTC class source | 58-byte frame | 185,454 bytes |
| PSTC compiled class | 58-byte frame | 234,994 bytes |
| PVID class source | 25-byte frame | 185,454 bytes |
| PVID compiled class | 25-byte frame | 234,994 bytes |

The right input includes the encoded four-byte artifact length. The input bytes and expected outputs were extracted from the independent scalar declaration-state VM transcript. The source and compiled artifacts are already retained in the declaration forest fixture. [Source witness and message pins](class-messages.json)

`Pq_blake2s_batch.digest` accepts exactly four pairs of byte strings. Each result equals ordinary unkeyed BLAKE2s-256 of the first string followed by the second. On little-endian ARM64, each lane carries an independent BLAKE2s state, with shared nonfinal block count and no tree-level hashes. Each lane completes its own remaining blocks and real final flag through the existing scalar compressor. Other targets use the scalar compressor throughout. The provider borrows contiguous blocks and copies a split or partial block into a bounded buffer. The calling VM must establish the input ranges, descriptors, outputs and per-run budgets.

## Reproduction

Use an OxCairo switch and a clang with sanitizer support. From the repository root, set the working prefix to any writable temporary directory.

```sh
dir=$(mktemp -d)
python3 bench/pq_blake2s_batch/fixture.py "$dir/class.spans"
dune build --profile release @runtest bench/pq_blake2s_batch/compare.exe
_build/default/bench/pq_blake2s_batch/compare.exe "$dir/class.spans"
for target in native fallback; do
  macro=
  if [ "$target" = fallback ]; then macro=-DCVM_BATCH_SCALAR; fi
  clang -O2 -g -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all \
    -DCVM_BATCH_STANDALONE $macro -Isrc/native -I"$(ocamlc -where)" \
    bench/pq_blake2s_batch/probe.c src/native/pq_blake2s_batch.c src/native/blake_compress.c \
    -Wl,-dead_strip -o "$dir/$target"
done
python3 bench/pq_blake2s_batch/qualify.py "$dir/class.spans" "$dir/native" "$dir/fallback"
```

Each sanitized binary passed 720 batches (2,880 independent Python hashlib digests), including zero lengths, mixed exact and partial final blocks, joins at and around block boundaries, unequal message lengths, unaligned pointers at 16 byte offsets, deterministic random bytes and all cyclic lane placements of the four genuine declaration inputs. The OCaml suite checks independent known answers and rejects invalid batch arities. The linker flag in the example is for macOS.

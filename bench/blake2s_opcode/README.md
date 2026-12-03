# BLAKE2s opcode execution

This benchmark compares the existing scalar executor with native batching of the standard Cairo BLAKE and BLAKE_FINALIZE opcodes. Both execute the same RFC 7693 compression function. The batch reads validated u32 cells directly, checks the eight output assignments, and records normal VM progress. The scalar executor handles invalid, unallocated and specially validated cells with its original error and memory behavior.

Run from the OxCairo checkout with the pinned OCaml switch.

```sh
dune runtest test/blake2s_opcode
dune exec bench/blake2s_opcode/benchmark.exe -- micro 100000
mkdir -p measured-trace
dune exec bench/blake2s_opcode/benchmark.exe -- audit "$PROGRAM" "$BINARY_INPUT" "$EXPECTED_PUBLIC_BYTES" measured-trace
```

The microbenchmark runs 100,000 compressions, alternating ordinary and final blocks across 128 messages, advancing AP to a separate eight-word output for every step. Both interpreters get one warm pass before timing. The audit runs the ordinary compiled pq-state program, including its input hint, CPU loop, secure finalization and exact public output check. Passing `-` for the trace path times untraced execution. With a directory it also exports complete relocated trace and memory, memory access bits and counts, range-check bounds, high-water marks, memory holes and public output for bytewise comparison. The resource snapshot uses OCaml Marshal and should be compared within a matched toolchain.

## Local measurement

Fifteen pairs per workload alternated executable order. Times below are medians in milliseconds. Speedups are medians of the paired ratios. VM timing covers the run loop and, for audit cases, secure finalization. Process wall includes startup, program preparation and output checking. See [validation.json](validation.json) for host, fingerprints, individual samples, traced artifacts and vector identities.

| Workload | Cairo steps | BLAKE / FINAL | VM before → after | VM speedup | Process speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| Compression stream | 100,000 | 50,000 / 50,000 | 49.56 → 7.74 | 6.39× | 1.69× |
| BLAKE2s transfer state | 594,486 | 124 / 131 | 5.44 → 5.04 | 1.07× | 1.03× |
| BLAKE2s declaration state | 7,826,067 | 13,222 / 67 | 66.14 → 59.03 | 1.12× | 1.09× |
| Separate BLAKE3 transfer control | 952,269 | 0 / 0 | 11.47 → 11.12 | 1.03× | 1.03× |

All three audit workloads produced identical trace, memory, resource snapshot and 110 public bytes in both executions. The BLAKE3 control provides a measure of run-to-run variation. The release result applies to the traced state transition. It does not measure a prover, a complete transaction execution or an entire node. Cairo step counts stay identical because this change speeds host execution of existing instructions.

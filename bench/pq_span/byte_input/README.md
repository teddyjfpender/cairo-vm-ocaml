# Bulk byte input for checked Cairo execution

The hint can load an immutable byte string into a newly allocated ordinary segment with one canonical felt per byte. The VM allocates the cells once, initializes them from unsigned bytes and publishes the segment with its used length. It owns the copy. Cairo reads, same-value writes, conflicts, subsequent growth, holes and tracing retain normal behavior. No input bytes are skipped during hashing.

Both software Cairo and the experimental two-span program used the new loader for the stack comparison. In 21 alternating pairs on the same Apple M4 Max, the large Sierra identity took **119.10× less VM time with BLAKE3** and **17.58× less with BLAKE2s**. Whole-process speedups were 18.10× and 4.25×. The input covers 185,479 bytes. Relative to loading the same byte-span program one cell at a time, changing the loader alone improved this VM timing 2.08× and 1.98×. These are execution measurements.

| Stage | BLAKE2s VM speedup vs software | BLAKE3 VM speedup vs software |
| --- | ---: | ---: |
| Source identity | 17.58× | 119.10× |
| Declaration state | 8.55× | 74.78× |
| Declaration transaction | 4.25× | 11.86× |
| Frozen transfer state | 1.32× | 2.90× |

The [timing receipt](paired.json) includes all paired VM/process times and step counts. The [artifact receipt](artifacts.json) compares the old and new hint loading paths with the same program over all eight workload/suite combinations. Relocated trace, relocated memory, access bits, resource counters, PC counts, span messages and public outputs matched. The source, declaration and transfer use the fixed inputs from the integrated replay.

```sh
dune build --profile release @runtest @install bench/pq_state/audit.exe
python3 bench/pq_span/integrated/replay.py "$perseverance" "$bindings" "$new_output" --pairs 1
python3 bench/pq_span/byte_input/check_artifacts.py _build/default/bench/pq_state/audit.exe "$new_output" "$perseverance"
```

For each timed pair, use the comparison command in the parent benchmark guide and `--pairs 21`. To isolate the loader, pass the same span program on both sides, the c1e8ea0 executable for software, and the new executable with `--experimental-vm`. To compare whole stacks, use the new executable for both programs.

Little-endian hosts can load each BLAKE message block with a bounded unaligned-safe memcpy and zero padding of the final short block. The portable shift-and-combine implementation handles other byte orders. With this additional change, 21 alternating comparisons against software on the same loader measured 205.06× BLAKE3 and 27.18× BLAKE2s VM speedups on source identity. Declaration-state VM speedups were 99.78× and 10.75×. Relative to the preceding byte-span implementation, word loading alone improved the large source run by 1.54× and 1.50×, and declaration state by 1.28× and 1.24×. All Cairo step counts remained unchanged. [Paired observations](word-load-paired.json)

On little-endian ARM64, complete groups of four BLAKE3 chunks now compute their four independent chaining values in parallel. Each lane uses its own 64-bit chunk counter. The original evaluator combines the four outputs using the regular parent and root rules and handles every incomplete group. Across 21 alternating pairs the BLAKE3 declaration state took **108.77× less VM time** than the software program and **21.06× less complete-process time**. Source identity ran **235.25× faster in the VM** and **19.75× faster in a fresh process**. The isolated chunk change improved these VM timings by 1.09× and 1.18× respectively. The short transfer did not improve. [Paired timings](chunk-paired.json)

The [C differential harness](chunk_check.c) compares 4,096 lane outputs to the scalar compression at aligned and unaligned message origins, including counters crossing the low 32-bit boundary. It also compares 1,300 complete digests with upstream BLAKE3 1.8.3 on inputs spanning chunk and tree boundaries. It passed under both address and undefined-behavior sanitizers in the ARM64 configuration and with `CVM_DISABLE_FOUR_CHUNKS`. Compile against the upstream portable reference with SIMD disabled for the independent library. The Dune provider tests additionally check the published digest vectors and the independent randomized transcript.

The two declaration stages were also executed consecutively in original and current form using identical inputs and expected public statements. Each of 15 alternating pairs included both process launches. Relative to the original 38,441,317 and 95,958,009 steps, BLAKE2s improved 39.87× in steps, 19.21× in total VM time and 7.57× in complete-process time. BLAKE3 improved 102.14× in steps, 65.78× in total VM time and 23.66× in complete-process time. [Two-stage observations](declaration-paired.json) · [Comparison command](declaration.py)

For deployment-style startup, pack each comparison program using `cairo-vm-ocaml program.json --pack_program program.packed`, then run the same `bench/pq_span/compare.py` command with both packed files and 21 alternating pairs. On large declaration state this measured **36.67×** fresh-process speedup for BLAKE3 and **4.78×** for BLAKE2s, including file loading, the VM, finalization and the expected-output check. Source identity gave 18.21× and 3.67× respectively. Packed declaration state measured 106.91× and 10.54× within the VM. The [packed timing receipt](packed-paired.json) includes all raw observations.

Validating eight Cairo cells together before extracting their bytes further reduced source-identity VM time by 7.6% in speedup-ratio terms for BLAKE2s and 9.7% for BLAKE3 (1.076× / 1.097×). The declaration-state VM speedups were 1.032× and 1.047×. Complete-process speedups ranged from 0.962× to 1.015×. These are 51 paired packed-program observations against the previous scanner. The scalar error path returns the first invalid cell, including holes in any of the eight positions. All eight original relocated artifacts matched. [Raw scanner comparison](scan-eight-paired.json)

To reproduce all four standard Cairo forest proofs, compile the suite programs using the Perseverance `pstc-span-transcript/compile-forest.sh` adapter. Run `python3 check_forest_proofs.py PSTC_STATE B2S_PROGRAM B3_PROGRAM FIXTURES_DIR NEW_OUTPUT_DIR` from this benchmark directory. `FIXTURES_DIR` is Perseverance's `tests/interop/external-proving/pstc-span-transcript`. The driver checks the program words, private tapes and expected output pins before proving, calls a fresh verifier and tests a modified, consistently supplied public claim.

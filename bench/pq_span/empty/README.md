# Fixed-suite empty-node tables

The two optional state-program variants return canonical 32-byte empty
digests from immutable Cairo program memory. The default compiler behavior
at `4ef581f` stores two little-endian u128s per digest covering both
suites, and reconstructs every requested byte at runtime. Both candidates
retain the checks on suite, node kind and height. The VM ABI and native
provider are unchanged.

| State workload | Baseline steps | Full table | Partial table | Partial VM speedup | Partial cold speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| BLAKE2s transfer | 402,134 | 379,870 | 381,977 | 1.08× | 1.02× |
| BLAKE3 transfer | 402,344 | 380,080 | 382,187 | 1.08× | 1.04× |
| BLAKE2s declaration | 225,777 | 206,417 | 206,927 | 1.05× | 1.03× |
| BLAKE3 declaration | 201,179 | 185,207 | 185,666 | 1.03× | 1.01× |

The full table stores 514 fixed-suite digests as directly addressable
Cairo bytes. Program length increases from 11,966 to 26,317 words. With
debug metadata, compiler JSON grows from 62.16 MB to 73.53–73.55 MB.
The fresh-process run was 7–8% slower for three workloads and 6.6%
slower for BLAKE2s transfer. The full table offers the lowest step count
in these measurements and a material cold-load penalty.

The partial table stores the two kinds at heights 0 and 241–256 as
bytes. It retains the full selected suite's packed limbs for all other
heights. Profiling the baseline found that these heights covered 43/46
lookups on both transfer fixtures and all 33/40 lookups on the BLAKE3
and BLAKE2s declarations. This choice was made after seeing the fixtures.
A different height distribution can favor the compact baseline. The partial
program has 12,053 words (+87). Compiler JSON at the measurement paths
was 62.15 MB, close to baseline. Debug paths also affect JSON size.

Both variants clear the 387,469-step transfer target on these inputs.
All four state comparisons reproduced the independent public statements
and byte-identical exported hash spans for each variant. The low transfer
step count includes host-backed byte-span hashing. A proof still requires
binding the executed program and every admitted span/hash relation.
This experiment measured neither proof size nor prover time.

## Exhaustive validation and reproduction

The table generator reads the Rust-produced canonical u128 table, verifies
its extent and limb range, selects the fixed suite and expands its words.
The independent test executes the actual compiled `cached_empty` function
for every contract-tree and class-tree height 0 through 256. Python
reconstructs each 64-byte PSTC Empty frame from its wire fields, hashes it,
and checks every Cairo-returned byte. Each candidate passed all 1,028
suite/kind/height cases and rejected the foreign suite, kind 4 and height
257 for each suite. Python BLAKE3 and hashlib BLAKE2s provide the independent
reference.

Compile a baseline with the parent directory's instructions. Add
`--empty-byte-rom partial` or `--empty-byte-rom full` for the two optional
variants. Use the same generated bindings and the same fixture inputs as
the parent. After compiling a state variant, check all heights with:

```sh
roots="$span_build:bench/pq_span:$bindings:$perseverance/protocol/cairo/pq-os/cairo:$perseverance/protocol/cairo/starknet-os-program/src/cairo:$perseverance/protocol/cairo/commitments/cairo"
"$cairo_compile" bench/pq_span/empty/check_all.cairo --cairo_path "$roots" --output "$span_build/check.json"
python3 bench/pq_span/empty/check_all.py "$suite" _build/default/bin/main.exe "$span_build/check.json"
```

Use `compare.py` on the baseline and each candidate with the same native
VM and expected public output. Paired VM and process speedups use the median
of 15 alternating-order pairs on an Apple M4 Max with OxCaml 5.2.0+ox and
cairo-compile 0.14.3a3. The cold measurement includes loading compiler JSON,
VM setup and execution, in a fresh process with ordinary filesystem caching.
The raw [full-table](full-paired.json) and [partial-table](partial-paired.json)
measurements include all runs.

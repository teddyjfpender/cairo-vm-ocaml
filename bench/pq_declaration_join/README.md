# Checked signed declaration and state-write join

The same 606,828-byte private witness and 94 public bytes from the standard Cairo join were executed on fixed BLAKE byte-span layouts. Both layouts preserve the SHA3-384 payload pin, complete ordered-writes digest, byte-by-byte Sierra equality, exact CASM identity and one-to-one matching of class/index writes. Their execution still requires a future proof component for the checked byte-span relation.

| Canonical signed declaration | Standard steps | Byte-span steps | Step reduction | VM before → after | Median paired VM speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| BLAKE3 | 32,905,625 | 1,143,124 | 28.79× | 421.28 → 16.60 ms | 25.31× |
| BLAKE2s | 13,117,841 | 1,143,126 | 11.48× | 89.37 → 16.73 ms | 5.32× |

Fifteen alternating pairs were collected using the same OxCairo executable. Median paired process-wall speedups including startup and loading were 19.19× and 4.35× respectively. These results measure the additional declaration check alone. [Individual samples and fingerprints](validation.json)

## Memory binding and remaining work

Five checked spans hash 841,513 bytes in each suite. One digests the exact 420,909-byte ordered writes. Two digest a 29-byte role prefix directly alongside the corresponding 185,450-byte Sierra or 234,990-byte CASM in the immutable writes. The last two hash the 53-byte runtime-handle and alias-key frames. Python independently verified all five exported records. Using these references avoids copying the complete artifacts into new contiguous frames for hashing.

The signed payload remains 185,911 bytes. Every header/size and opaque native record is byte-checked, along with the 385 metadata bytes of each Declare. The claimed source is explicitly byte-checked by its digest instance. Exactly 32 equalities per unrolled group plus an exact tail require the signed Sierra bytes to equal the source row. This also establishes byte bounds on those signed bytes. The existing product Keccak/SHA3 code packs and hashes that same payload. The process never accepts a host assertion that two distinct VM ranges alias.

In each measured suite, Keccak's 25-byte packing costs 528,952 steps and the direct source equality groups cost 405,652. Removing the latter would require an authenticated shared representation of the source in both public preimages or an independently verified equality relation. A host cache keyed only by supplied digests cannot establish byte equality.

## Reproduction

Supply the previously authenticated transaction and state outputs and their matching payload/state input. Use the matching release of Perseverance with the standalone declaration checker, generated Cairo bindings and the reviewed Cairo 0 compiler. Each compilation/output directory must be fresh.

```sh
python3 bench/pq_declaration_join/prepare.py "$payload" "$state" "$tx_public" "$state_public" "$witness"
python3 bench/pq_span/compile.py "$suite" declarations "$perseverance" "$bindings" "$build" --compiler "$cairo_compile"
dune build bench/pq_state/audit.exe bench/pq_envelope/fault.exe
vm="$PWD/_build/default/bench/pq_state/audit.exe"
python3 bench/pq_span/compare.py "$vm" "$standard_program" "$build/program.json" "$witness/input" "$witness/expected"
"$vm" "$build/program.json" "$witness/input" "$witness/expected" 100000000 counts.txt words.bin spans.bin
uv run --no-project --with blake3==1.0.8 python bench/pq_span/check_records.py "$suite" spans.bin
uv run --no-project --with blake3==1.0.8 --with cryptography==46.0.3 python bench/pq_declaration_join/check.py "$suite" "$vm" "$build/program.json" "$witness/input" "$witness/expected"
_build/default/bench/pq_envelope/fault.exe "$build/program.json" "$witness/input" 469 missing
```

Controls include two signed declarations with interleaved class/index writes. Rejections cover a stale writes pin, mismatched signed IDs or raw bytes, a missing or repeated class row, class removal, reused rows, and changes to the index key and contents. Semantic substitutions recompute both public digests before execution. Thirty additional malformed or absent cell probes across the two suites failed before public-output checking.

The [fixed-suite rate-packing and equality experiment](../pq_byte_ops/README.md) includes subsequent transaction, state and declaration-join measurements.

# Checked SHA3-384 rate packing and declaration equality

A signed native declaration carries 185,450 bytes of Sierra. Its 185,911-byte block payload passes through the transaction checker, then the state checker applies the changes that include 234,990 bytes of CASM. Both checked programs produced the same 142 transaction and 110 state public bytes as the standard Cairo programs. The optional declaration join makes a further 94 public bytes available to an auditor.

| Suite | Transactions, standard → checked steps | State, standard → checked steps | Sum, standard → checked | Step reduction | VM speedup | Process wall speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| BLAKE3 | 8,407,782 → 111,060 | 25,342,979 → 201,179 | 33,750,761 → 312,239 | 108.09× | 35.15× | 15.75× |
| BLAKE2s | 4,034,582 → 111,062 | 5,415,582 → 225,777 | 9,450,164 → 336,839 | 28.06× | 5.87× | 3.19× |

These are standalone VM executions on an Apple M4 Max. Each of 15 alternating pairs runs the two stages sequentially. Wall timing includes process launch, program loading and checking both public outputs. The state stage uses the existing checked BLAKE layout. Eliminating repeated Cairo packing reduces transaction steps in both suites. The two controls have substantially different BLAKE costs before acceleration. The counts exclude account signature verification, Blockifier execution, consensus, and proof construction. A transfer requires its own fixture for comparison. [All samples, program fingerprints and public outputs](validation.json)

| Additional declaration join | Standard steps | Prior checked steps | Current steps | Standard/current | Prior/current paired VM speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| BLAKE3 | 32,905,625 | 1,143,124 | 110,127 | 298.80× | 1.36× |
| BLAKE2s | 13,117,841 | 1,143,126 | 110,129 | 119.11× | 1.35× |

The optional join links signed declarations to both live class and runtime handle rows, including exact source bytes and the compiled ID. Its 606,828-byte witness contains the signed block and exactly 420,909 bytes of ordered writes. The measured transactions use four checked BLAKE spans over 185,890 input bytes. State uses 63 spans over 848,355 bytes for BLAKE3 or 67 spans over 849,119 bytes for BLAKE2s. The optional join uses five spans over 841,513 bytes in either suite.

## Byte operation ABI

The opt-in fixed-suite layouts end in `_byte_ops`. Each instance consumes four input cells and writes five result cells. Ordinary initialized, write-once VM memory supplies every byte. Inputs with missing cells, pointers or felts outside the byte range fail. Temporary segments and builtin source segments are excluded.

| Mode | Left | Right | Byte count | Five outputs |
| --- | --- | --- | ---: | --- |
| 0 | Source pointer | Felt zero | Exactly 104 | Little-endian unsigned words of 25, 25, 25, 25 and 4 bytes |
| 1 | First source pointer | Second source pointer | 0 through 1 MiB | 1, 0, 0, 0, 0 after bytewise equality and range checks |

The rate operation supplies the five input words to the existing Cairo bitwise XORs and Keccak permutation. Domain separation, exact message length, the final partial rate and FIPS padding stay in Cairo. Both signed and state sources must compare equal for mode 1 to succeed. Secure finalization checks every declared instance, including unused results. The descriptor limit is 131,072 and the per-run 256 MiB shared byte-work limit charges both compared inputs with a 64-byte minimum per instance.

The signed transaction and join each consume 1,787 full-rate operations. The join adds one 185,450-byte equality operation. An independent reader checked all inputs, expected offsets and computed outputs against the public payload and write pins. For the first rate the domain crosses the payload boundary, so the checker verifies the scratch block by value. The VM separately checks every public output, including the ordered transaction digest. The controls include freshly signed transactions, four padding boundaries, a multi-declaration block, interleaved writes, independent public re-pinning of malformed records, 30 malformed VM cell probes across both suites and 36 altered operation transcripts.

Lean 4.29 verified injectivity at fixed length of little-endian base-256 packing, 200-bit and 32-bit output bounds, and equivalence of recursive byte comparison with list equality. This theorem covers the mathematical relation. The OCaml implementation and its connection to immutable Cairo memory were differentially tested. A proof of the implementation and a proof-system component binding operations to authenticated memory remain open. The runner rejects proof mode, PIE and AIR export for these layouts. [Lean specification](Bounds.lean)

## Reproduction

Use the raw signed payload, state witness and public pins corresponding to the hashes in the receipt. Generate the join witness with `bench/pq_declaration_join/prepare.py`. Supply the matching Perseverance checkout, generated Cairo bindings, standard programs and reviewed Cairo compiler. Use fresh output directories.

```sh
python3 bench/pq_span/compile.py "$suite" transactions "$perseverance" "$bindings" "$tx" --checked-envelope --byte-ops --compiler "$compiler"
python3 bench/pq_span/compile.py "$suite" state "$perseverance" "$bindings" "$state" --compiler "$compiler"
python3 bench/pq_span/compile.py "$suite" declarations "$perseverance" "$bindings" "$join" --byte-ops --compiler "$compiler"
dune build @runtest bench/pq_state/audit.exe bench/pq_envelope/fault.exe
lean bench/pq_byte_ops/Bounds.lean
vm="$PWD/_build/default/bench/pq_state/audit.exe"
python3 bench/pq_byte_ops/compare_stages.py "$vm" "$std_tx" "$std_state" "$tx/program.json" "$state/program.json" "$payload" "$state_input" "$tx_public" "$state_public"
"$vm" "$join/program.json" "$join_input" "$join_public" 100000000 pcs.txt words.bin spans.bin ops.bin
uv run --no-project --with blake3==1.0.8 python bench/pq_byte_ops/check_trace.py "$suite" "$join_input" "$join_public" ops.bin
uv run --no-project --with blake3==1.0.8 python bench/pq_byte_ops/test_transcript.py "$suite" "$join_input" "$join_public" ops.bin
uv run --no-project --with blake3==1.0.8 python bench/pq_span/check_records.py "$suite" spans.bin
uv run --no-project --with blake3==1.0.8 --with cryptography==46.0.3 python bench/pq_declaration_join/check.py "$suite" "$vm" "$join/program.json" "$join_input" "$join_public"
```

## Integrated declaration comparison

The local `experiment/perseverance-verified-execution` branch combines the checked byte-segment loader, BLAKE3 four-chunk path, byte operations and independent state checkers. In 21 alternating pairs on the original signed declaration, both stages together used 336,839 BLAKE2s or 312,239 BLAKE3 instructions. Relative to the frozen original, the reductions were 114.12× and 307.32× respectively. Fresh packed-program process times improved by 13.22× for BLAKE2s and 41.83× for BLAKE3. The corresponding VM-time improvements were 27.61× and 94.24×. Launching both programs from compiler JSON gave 8.74× / 27.42× complete-process speedups and 27.17× / 93.91× VM speedups. Each run checked the complete 142-byte signed-envelope statement and 110-byte state statement. [Every paired observation and artifact hash](integrated-paired.json)

Use the two original packed programs in [original-declaration-programs.zip](original-declaration-programs.zip) and the suite-specific inputs and expected outputs from Perseverance’s `domains/execution/pq-snos/fixtures/large-declaration.zip`. Compile the experimental transaction with `bench/pq_span/compile.py SUITE transactions REPO BINDINGS OUTPUT --checked-envelope --byte-ops` and the state program with `bench/pq_span/compile.py SUITE state REPO BINDINGS OUTPUT`. Pack each using `cairo-vm-ocaml program.json --pack_program program.packed`, then run `compare_stages.py VM OLD_TX OLD_STATE NEW_TX NEW_STATE PAYLOAD STATE_INPUT TX_OUTPUT STATE_OUTPUT --pairs 21`. Verify the six executable digests against the receipt. Capture and check the extra optional declaration join separately.

The integrated VM subsequently specialized the same 104-byte checked rate conversion. It validates every source cell before publishing any field slot, packs the limbs directly and uses the normal field representation. All four declaration transaction/join traces, relocated memories, resource records, operation transcripts, BLAKE transcripts and outputs matched the preceding runner. Across 41 alternating pairs, the individual transaction VM ran 1.094× / 1.110× faster for BLAKE2s / BLAKE3. Across 31 alternating pairs against the original packed programs, **both consecutive stages** ran 28.76× / 103.59× faster in the VM and 12.90× / 42.76× faster across both complete processes. Step counts were identical to the preceding integrated run. [Timings and matched artifacts](direct-rate-paired.json)

Against the current four-word product Cairo on the **same final runner**, 21 alternating packed-program comparisons of those two stages gave 9.62× VM and 4.84× process speedup for BLAKE2s and 58.73× VM and 25.01× process speedup for BLAKE3. The four-word programs used 9,450,164 and 33,750,761 steps. The observations and four-word executable identities use the `four_word_to_native_packed` and `four_word_packed_sha256` fields in the same receipt.

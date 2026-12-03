# Checked SHA3 envelope for signed declarations

This local Cairo execution experiment keeps the signed PVID wire format, domain and standard Keccak permutation. It changes how the transaction program constrains and packs the envelope's bytes. A 185,911-byte envelope containing the same signed 185,450-byte Sierra class produces the same 142 public bytes and the same four exported BLAKE digest records. The four digest calls cover 185,890 bytes.

| Signed declaration transaction | Canonical software | Prior byte-span program | Checked envelope | Speedup vs software | Speedup vs prior |
| --- | ---: | ---: | ---: | ---: | ---: |
| BLAKE3 Cairo steps | 8,407,782 | 1,693,665 | 739,545 | 11.37× | 2.29× |
| BLAKE2s Cairo steps | 4,034,582 | 1,693,667 | 739,547 | 5.46× | 2.29× |

Across fifteen alternating pairs, median VM times for the earlier and current byte-span programs were 17.47 and 10.63 ms for BLAKE3, and 17.56 and 10.76 ms for BLAKE2s. Median paired VM speedups were 1.64× and 1.63×. Process speedups were 1.42× and 1.40×. These are single-program execution measurements. The experimental byte-span verifier and proof component still require implementation. [Timing samples, input fingerprints and negative results](validation.json)

## Why the byte bounds hold

The first 72 bytes receive ordinary Cairo byte range checks, as does each four-byte record size. Invoke and DeployAccount records receive range checks over their entire contents. A Declare record constrains its first 385 bytes in Cairo, proves its exact length equals 385 plus its declared source length, and passes the remaining cells directly to the BLAKE byte-span instance. That instance requires each input cell to contain an assigned integer from 0 through 255 and binds its digest to the signed source ID. At the end of the record list, the parser asserts that zero input bytes remain. Empty, mixed and multi-record envelopes follow the same rules.

The SHA3-384 rate remains 104 bytes. A straight little-endian Horner chain packs each 25-byte group into a 200-bit Keccak cell. Four such cells and four further bytes cover each full block. Domain prefix, padding and digest extraction use the existing SHA3 logic. On this declaration, the compiled byte-validation loop falls from 813,333 to 1,969 steps. The previous nested packing helpers used 671,912 steps. The new pack25 uses 528,952.

The next packed-input ABI would use the same immutable bounded words for the source digest and Keccak absorption. It would have to define the byte order, offset, length, final partial word and zero padding, and bind every logical byte consumed by the signed parser to its packed representation. An independently supplied array of packed limbs can encode a different payload despite satisfying Keccak's input bounds. The measured implementation derives all packed cells from the checked bytes in Cairo.

## Reproduction

Build the two gates with the OxCaml switch. The variables below identify the matching Perseverance checkout, its generated Cairo binding directory, and the signed declaration payload/public output for the chosen suite. Use a fresh directory for each compilation.

```sh
dune build bench/pq_state/audit.exe bench/pq_envelope/fault.exe
python3 bench/pq_span/compile.py "$suite" transactions "$perseverance" "$bindings" "$prior"
python3 bench/pq_span/compile.py "$suite" transactions "$perseverance" "$bindings" "$checked" --checked-envelope
vm=_build/default/bench/pq_state/audit.exe
python3 bench/pq_span/compare.py "$vm" "$prior/program.json" "$checked/program.json" "$payload" "$expected"
uv run --no-project --with blake3==1.0.8 --with cryptography==46.0.3 python bench/pq_envelope/controls.py "$suite" "$checked/program.json" "$vm" "$perseverance"
_build/default/bench/pq_envelope/fault.exe "$checked/program.json" "$payload" 185910 missing
```

Each suite passed independent wallet controls for empty, signed Invoke, signed DeployAccount, signed Declare, and mixed records. Four further declarations exercise final rate remainders 0, 1, 102 and 103. A surplus envelope byte fails in Cairo. The malformed-cell check replaces header, record, metadata or source cells with 256, a pointer or an unassigned cell, including the final source byte. All 48 probes across the suites failed within the VM before public-output comparison.

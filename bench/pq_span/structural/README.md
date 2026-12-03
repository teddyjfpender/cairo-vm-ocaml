# Fixed-width copies in the PSTC transfer

The baseline is the secure byte-span VM and Cairo experiment at `40aedd4`.
This experiment changes the compiled Cairo program. The VM, span provider,
input, public statement and work budget are identical within each pair.

| State workload | Before | After | Reduction | Paired VM time speedup |
| --- | ---: | ---: | ---: | ---: |
| BLAKE3 transfer | 473,812 | 402,344 | 15.1% | 1.24× |
| BLAKE2s transfer | 473,862 | 402,134 | 15.1% | 1.23× |
| BLAKE3 declaration | 239,062 | 201,179 | 15.8% | 1.03× |
| BLAKE2s declaration | 266,204 | 225,777 | 15.2% | 1.04× |

The original BLAKE3 transfer spent 60,566 instructions in generic memcpy
and 25,484 in the PSTC node-copy helper. Each PSTC frame now builds its
62-byte version-1 header directly in Cairo memory. This produces each
constant, owner byte, kind, domain and big-endian length at its wire offset.
The matcher still constrains the algorithm to the requested fixed suite.
Each 32-byte result is materialized in ordinary immutable memory using
32 explicit builtin output reads. The node-copy helper specializes length
32 using the same 32 source/destination equalities and keeps its original
recursive body for other lengths.

The comparison keeps trie searches, digest and owner comparisons, bounds
checks, leaf/branch validations, signatures and BLAKE computations. In the
optimized BLAKE3 transfer, the top functions are still trie prefix search
(41,720 steps), packing validation (39,806) and unsigned division (39,012).
Their counts are identical to the baseline. Together they account for
30.0% of the optimized trace. Eliminating every instruction in these three
functions would give a theoretical 1.43× additional speedup. An
implementation would have to pay for equivalent lookups and validity checks.

The standalone 185,479-byte source identity call fell from 504 to 178 Cairo
steps for both suites. The full declaration transaction program fell from
1,693,665 to 1,692,401 for BLAKE3 and from 1,693,667 to 1,692,403 for
BLAKE2s. Both programs also reproduced the prior public output and complete
span stream. Reducing output copies makes little difference to the longer
transaction, where the envelope validation remains dominant.

## Verification

The state fixtures produced their independently supplied 110-byte public
statements. Every record in the exported stream matched the prior run byte
for byte, including both span lengths, all input bytes and all 32 result
bytes. Each transfer made 131 hash calls over 14,690 bytes. The BLAKE3
declaration made 63 calls over 848,355 bytes; the BLAKE2s declaration made
67 over 849,119 bytes. Python BLAKE3 and hashlib BLAKE2s independently
verified each record. Flipping bit zero at input offsets 0, 1,187, 2,374
and 4,747 caused Cairo assertions or range checks to reject both transfer
fixtures in both builds.

[Input, public-output and span-trace checksums](checksums.json) and
[15 alternating-order timing pairs per fixture](paired.json) were recorded
on an Apple M4 Max with OxCaml 5.2.0+ox and cairo-compile 0.14.3a3. Times
measure a single local machine and include ordinary variance. Steps are
deterministic. Follow the parent directory's compile instructions at
`40aedd4` and this revision, with the same generated four-word bindings.
Pass the two resulting programs to `compare.py`. For each run, export the
span stream with `audit.exe`, use `cmp` on the two streams, then run
`check_records.py` with the desired suite.

These are execution results. A proof of the byte-span layouts still needs
constraints binding both span pointers, byte lengths and values to Cairo
memory and enforcing each BLAKE hash. The copy changes preserve Cairo
equalities, but these measurements provide no proof-size or proving-time result.

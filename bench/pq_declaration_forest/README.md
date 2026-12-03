# Two-forest state and class verification for a single Declare

This separate Cairo experiment accepts the two full-width inserts required by
one native declaration alongside storage and nonzero contract metadata writes.
The frozen process-test inputs contain a 185,450-byte Sierra artifact and a
234,990-byte executable, two 38-byte alias payloads, two fee-token writes and
one contract metadata write. BLAKE2s orders the alias before the primary
class. BLAKE3 orders the primary first.

The program hashes the unmodified, ordered, 420,909-byte update body. It
authenticates both contracts and classes roots at both endpoints and joins
every disclosed leaf and original write to its exact path and position. Its
closed subtree checks preserve the old and new owner, prefix, depth, shape
and full digest. Class leaves use PSTC domain 5. Each new leaf must have a
single insertion at its keyed path and must have been absent on the old side.
The program recomputes the domain-7 source and domain-8 executable commitments
from actual length-prefixed artifact spans.

The program recomputes PVID source and executable IDs, the role-8 VM handle
with its canonical mask, and the role-10 reverse mapping key. It checks the
PVSI/PVCI framing and the full 32 bytes in both alias payloads. This links the
two class rows irrespective of their order. The code binds the artifacts to
the statement. Transaction authentication, Sierra compilation and consensus
finality have separate verifiers. The public output here is compared to the
retained sequential state verifier's 110 bytes, confirmed independently by
the native Rust planner. This run did not obtain a fresh quorum certificate
or generate an execution proof.

| Real signed Declare, state verification | BLAKE2s | BLAKE3 |
| --- | ---: | ---: |
| Optimized sequential program, steps | 203,675 | 183,099 |
| Two-forest program including PVID class linkage, steps | 23,009 | 20,343 |
| Host byte-span calls | 55 | 47 |
| Host bytes hashed | 1,268,282 | 1,267,252 |
| VM execution, sequential / forest median ms | 7.377 / 6.767 | 6.888 / 6.461 |
| Whole process, sequential / forest median ms | 21.576 / 13.699 | 20.903 / 13.191 |
| Private tape, bytes | 424,331 | 423,753 |

Twelve alternating paired process starts for each suite used warm filesystem
caches. paired.json retains every observation. The host reads the large
artifacts once through the original update body, again for PSTC commitments
and again for PVID identities. The separate 8.85× and 9.00× Cairo step
improvements therefore give smaller reductions in native elapsed time. The
sequential state checker does not itself perform the added PVID identity
joins. The timings exclude producing the witness and verifying signatures.

## Reproduce

Extract declarations.zip into a writable directory D. Each `SUITE.input` is
the original product's state inventory and ordered writes, `SUITE.payload`
is the captured signed declaration and `SUITE.output` is the retained state
statement. fixtures.json identifies each file and each generated forest by
SHA-256. Use Cairo 0.14.3a3, the standard bindings from the product replay
build and the PQ byte-span execution harness. For each suite:

```sh
pstc-forest-capture SUITE D/SUITE.input D/SUITE.output > D/SUITE.table
python3 bench/pq_declaration_forest/encode.py D/SUITE.table D/SUITE.output D/SUITE.forest
python3 bench/pq_declaration_forest/compile.py SUITE PERSEVERANCE BINDINGS D/SUITE-full CAIRO_COMPILE
AUDIT D/SUITE-full/program.json D/SUITE.forest D/SUITE.output 100000 D/SUITE.pcs
```

Run `python3 bench/pq_declaration_forest/check.py D AUDIT` with the Python
blake3 package. The two positive and 72 negative cases include artifact or
alias substitution with fully rehashed new class leaves, ancestors, class and
overall roots, update digest and public statement. They also cover wrong
class keys, duplicate/missing class rows, oversized/truncated artifacts,
malformed witness framing and independent public statement substitution.

This variant bounds the tape to 1 MiB, each artifact to 512 KiB, each side to
128 disclosed leaves and the ordered list to 128 writes. It requires exactly
two distinct, newly inserted class keys. The source and compiled artifacts
of the primary must each exceed 38 bytes; alias payloads have exactly 38.
Class deletes, replacements and blocks with multiple declarations remain
outside this variant. The original bounded transfer checker and product
forest RPC retain their 64 KiB limit.

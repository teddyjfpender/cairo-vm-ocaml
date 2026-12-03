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

## Independent BLAKE2s class messages in one VM batch

The reordered Cairo program writes four consecutive ordinary 36-cell span
records before consuming their outputs. The first two hash the canonical
PSTC class source and executable. The next two derive their PVID identities.
Each pair of records referencing the same artifact has an identical Cairo
memory pointer and length. The VM can validate and collect that body once
and hash it independently under both prefixes. On ARM64 the provider uses
four-lane NEON for common interior blocks. It handles each lane's own length,
tail, counter and finalization. The existing scalar VM runs the same Cairo
instructions and produces the same four 32-byte results.

The optimization requires assigned ordinary non-builtin source segments,
exact prefix lengths 58, 58, 25, 25, physically identical shared spans and
lengths between 4,096 and 524,292 bytes including each four-byte length.
All four inputs must fit the remaining scalar work budget at their full
logical sizes. A miss, incomplete later descriptor, unreadable later byte,
partly cached group or insufficient remaining group budget leaves the
scalar deduction order intact. The successful group charges four messages,
marks the checked ranges, and caches each digest in its own scalar record.
Finalization still checks every supplied output. The original profile and
the BLAKE3 path keep their existing wire layouts.

| BLAKE2s signed Declare | Cairo steps | VM median ms | Complete process median ms |
| --- | ---: | ---: | ---: |
| Sequential state verifier | 203,675 | 7.291 | 20.429 |
| Original class-linking forest with scalar hashes | 23,009 | 6.973 | 14.067 |
| Reordered class-linking forest with scalar hashes | 23,023 | 6.982 | 14.078 |
| Same reordered program with shared reads and SIMD | 23,023 | 5.647 | 12.704 |

batch-paired.json retains all 24 permutations of these four fresh-process
runs. Scalar and batched execution of the reordered program yielded 1.241×
median paired VM speedup and 1.106× median paired process speedup, with wins
in all 24 pairs on this M4 Max. The SIMD stage covers both gathering each
large artifact once and parallel compression. Host time includes full
secure execution; it excludes witness construction, compilation, proving
and signing. The benchmark's scalar switch is confined to the audit harness.

To reproduce, compile the reordered program using this branch and retain a
separate original forest program from 999c34d. Use check_batch.py with the
audit runner, reordered program/data directory and original program/data
directory. It rehashes all 55 scalar claims with Python hashlib, compares
their multiset with the original, and checks exact ordered claims and PC
counts against scalar execution of the reordered program. check.py retains
the 72 malformed statement/witness cases for both suites. Run
`dune runtest test/pq_byte_batch test/pq_byte_span test/pq_byte_hash` for VM
boundary tests, including an output substitution at each of the four lanes,
a future hole, a later-filled byte, insufficient budget, a nonshared pointer,
repeat deductions and BLAKE3 isolation. The format of proof claims remains
one per ordinary scalar span. A proof for the specific reordered Cairo
artifact requires its own program identity.

### Combined signed declaration on the SHA3-384 runtime

The same batch was also measured inside the combined transaction, class-state
and declaration-linking program. Its 346 public bytes match the separate
142-byte transaction, 110-byte state and 94-byte declaration-join statements.
The compact encoding carries only one copy of the attached Sierra bytes.

| BLAKE2s representation | Input bytes | Cairo steps, scalar and SIMD | VM ms, scalar → SIMD | Whole process ms, scalar → SIMD |
| --- | ---: | ---: | ---: | ---: |
| Compact | 424,792 | 35,262 | 3.163 → 2.797 | 8.613 → 8.133 |
| Full signed input | 610,246 | 32,930 | 3.587 → 2.987 | 9.001 → 8.538 |

Each row includes 36 interleaved triples, alternating the original scalar
program, the reordered scalar program, and the identical reordered program
with batch deduction. On the compact input the paired median speedups were
1.125× for VM execution and 1.044× for the complete process. SIMD won 34 of
36 VM comparisons and 26 of 36 process comparisons. The full signed case
gave 1.197× and 1.049×, with 36 and 33 wins respectively. This uses packed
programs and byte-segment input on the integrated runtime. The preceding
state-only experiment used JSON loading and a different input loader.

The physical gate compares SHA-256 for relocated memory, trace, resource
counters and watched ranges, PCs, BLAKE claim bytes, SHA3 transcript and the
byte-ops record in both modes for both suites and representations. Each
matched exactly. The combined BLAKE2s program emits 58 independent BLAKE
claims covering 1,268,693 bytes and executes one four-message batch. The
BLAKE3 control executes zero batches. The signed and compact rejection gate
checked 28 malformed cases across both suites. These are execution and
artifact measurements; no proof timings are included.

fused-batch.json retains the 72 paired triples, program and witness pins,
and physical artifact fingerprints. Reproduce with fused_batch.py followed
by the combined declaration's check.py. Supply the integrated audit
executable, packed reordered-program directory, original signed/compact
programs and reference witnesses directory, a fresh artifact directory, and
the desired receipt path.

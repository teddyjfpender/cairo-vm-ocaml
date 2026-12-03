# One-declaration verification in OxCairo

The two fixed-suite programs combine three existing public statements. The
first 142 bytes commit to the signed transaction list and SHA3-384 envelope,
the next 110 to the ordered writes and both state endpoints, and the final
94 to the declaration join. Each run compares all 346 bytes with results
from the three existing programs. The checked class forest binds the exact
signed source and compiled IDs to the two new primary and alias rows.

The full input is a four-byte big-endian length, the complete original
signed payload, and the class forest. The compact input is the first 461
bytes of the same signed declaration followed by the forest. In the latter
program the same authenticated Sierra span supplies both its stored source
and its signed attachment. It hashes the literal payload domain, header
and all attached bytes with SHA3-384. This removes 185,454 witness bytes
for the captured declaration, including its redundant outer length field.
Both programs admit one Declare and the class forest limits apply. Native
signature verification, Sierra compilation, execution and finality have
separate checks.

## Reproduce

Use the fixtures and forest preparation in [the class forest experiment](../pq_declaration_forest/README.md).
Generate the transaction source with the same product checkout, bindings
and Cairo compiler as the forest. For example, with suite S and a writable
directory D, use the following commands with the uppercase parameters set
to local paths.

```sh
python3 bench/pq_span/compile.py "$S" transactions "$PRODUCT" "$BINDINGS" "$D/tx" --checked-envelope --sha3-span --compiler "$COMPILER"
python3 bench/pq_signed_declaration/compile.py "$S" "$D/tx" "$D/$S-full" "$PRODUCT" "$BINDINGS" "$D/fused" "$COMPILER"
python3 bench/pq_signed_declaration/compile.py "$S" "$D/tx" "$D/$S-full" "$PRODUCT" "$BINDINGS" "$D/compact" "$COMPILER" --compact
python3 bench/pq_signed_declaration/check.py "$AUDIT" "$D/fused/program.json" "$D/compact/program.json" "$D/$S.payload" "$D/$S.forest" "$TX_OUTPUT" "$STATE_OUTPUT" "$JOIN_OUTPUT"
```

Supply the original 142-, 110- and 94-byte reference outputs. The audit
exports the native SHA3 call after secure finalization. The check compares
both entire preimages, their split boundaries, all 48 digest bytes and both
public occurrences of the digest against Python hashlib. It also exercises
malformed lengths, tags, counts, altered signed class identifiers, trailing
and truncated input, and substituted source bytes with updated public
payload hashes. These rejection controls must fail before public comparison.

## Independent transaction and state programs

The retained two-stage measurement uses 21 alternating pairs on Apple
silicon. Each pair runs two separate processes per variant and checks 252
public bytes. The SHA3 transaction program and class forest run separately.
The table excludes the additional declaration join, preparation, signing
and proving. The VM clock includes secure finalization. Process time
includes launch, input and expected-output checks. The raw samples and
SHA-256 identities are in [two-stage.json](two-stage.json).

| Suite | Historical steps | Native steps | VM speedup | Whole-process speedup |
| --- | ---: | ---: | ---: | ---: |
| BLAKE2s | 38,441,317 | 32,492 | 66.45× | 20.28× |
| BLAKE3 | 95,958,009 | 29,824 | 274.87× | 65.24× |

Against the newer four-word Cairo reference the same candidates measured
22.22× and 160.51× faster in the VM and 7.49× and 38.65× across processes,
respectively. These timings used scalar BLAKE2s. Changing the verifier's
witness representation does not change the product block format.

The three-stage [benchmark](compare.py) additionally checks the exact
94-byte standard join and compares all three outputs with the fused public
statement. In 21 interleaved trials the compact BLAKE2s program measured
2.940 ms in the VM, down from 285.930 ms across the three reference stages
(97.28× paired). BLAKE3 measured 2.235 ms, down from 1,020.722 ms
(459.44× paired). Complete three-process versus one-process speedups
were 40.41× and 149.82×. [paired.json](paired.json) records the standard
join identity, both witness formats, stage-level timings and sample order.

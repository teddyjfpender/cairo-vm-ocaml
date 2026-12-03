# Two-forest execution experiment

The Cairo program authenticates the old and new contracts forests against the
independently supplied 110 public bytes: fixed suite descriptor, old root,
ordered update hash, new root. The classes root must stay identical. Supported
updates are fixed-width storage and nondeleting metadata operations. Creating
a contract through storage, insertion, disclosed storage deletion and compressed
Patricia rebalancing are supported. Class declaration, whole-contract deletion
and deletion of an unopened storage slot are outside this variant.

The private byte tape contains the original ordered update body, both state
root payloads, untrusted depth-first openings and a proposed leaf/write
permutation. Cairo computes each full hash over canonical framing and checks
every child link. Branches and edges cannot contain empty children, edges
cannot lead to another edge, size and remaining height are bounded, and edge
padding is checked. A leaf key must equal the full accumulated path. A
256-bit key is represented by its Cairo field residue and low byte. This
representation is injective on byte-checked keys because the prime is odd
and its product with 256 exceeds 2^256. Every undisclosed subtree must
reappear at the same context, prefix, depth and full digest in DFS order.
A new edge above an opaque subtree requires an old edge at that position;
a new binary requires an old binary or edge. New contract leaves with zero
class and nonce must disclose a nonempty storage root.

Every actual old leaf, new leaf and original write is matched to one sorted
identity group. All three witness index lists are bounded. Writing distinct
serial numbers to each visited index prevents duplication, and the final
counts require exhaustive coverage. Strict group order prevents splitting
one key across groups. Writes in a group are checked in original index order,
so the last write wins. All input values and nonces are checked against the
Stark field modulus. Metadata and unchanged values, storage deletion and
default metadata on first storage creation are checked in Cairo.

The source projection and statement used by the encoder are prover-side
conveniences. Verification consumes neither a host-computed root nor a
trusted projection index. The trusted verifier must select the exact program,
suite, and 110 expected bytes from the parent checkpoint, certified payload's
execution writes, and proposed header. The experimental byte-span builtin
still lacks a proof layout; a local Cairo execution receipt alone cannot
authorize a production proof-based block acceptance.

The first retained joined variant took 45,132 steps on each transfer, 8,550 on
each storage deletion. The transfer uses 82 span calls over 11,416 bytes; the
deletion uses 14 over 2,002 bytes. They matched all 110 expected bytes for
each suite. Numbers compare state transition execution only.

The final native verifier uses 34,912 steps, 78 hash calls and 10,784 hashed
bytes for the transfer with either suite. The deletion uses 6,596 steps, 12
calls and 1,750 bytes. Relative to the frozen sequential BLAKE2s and BLAKE3
transfer programs this reduces steps 111.0× and 230.2×. Against the optimized
sequential checker the factor is 10.55× for both. The software hash variant
uses 224,647 and 494,978 steps respectively for transfer, and 37,201 and
83,398 for deletion. The native limits are 64 KiB per witness, 128 writes,
and 128 disclosed leaves per side. Metadata operations with both a zero class
and zero nonce are unsupported.

See paired.json for all 18 interleaved process samples per suite and case.
On this M4 Max the frozen / optimized sequential / forest transfer medians
were 24.80 / 3.43 / 0.79 ms of VM execution for BLAKE2s and 66.68 / 3.54 /
0.79 ms for BLAKE3. Whole-process medians were 33.88 / 16.06 / 6.97 ms
and 76.50 / 16.30 / 6.95 ms respectively. Witness encoding from an existing
projection added a separately timed 0.26–0.27 ms. The measurements exclude
source database reads, transaction execution and capture of the projection.
Run compile.py per suite, encode.py per statement, and check.py on the output
directory to repeat the positive and malformed-witness gates. benchmark.py
interleaves all six possible orders of the three programs.

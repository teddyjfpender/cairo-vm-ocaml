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

### Producing a witness from a real node

The Perseverance example `pstc-forest-capture` replays the native planner using
the node's original serialized inventory and ordered writes. It checks the
input descriptor and parent root, hashes the original ordered body, derives
the resulting root and checks all three fields against the supplied statement.
It emits canonical hash preimages, including intermediate ones which the
private tape encoder discards. There is no dependency on a fixture projection.

For a historical block, take `audit-input` from the node's `export-replay HEIGHT
--decided VALUE audit-input` command. Obtain the fixed 110-byte statement
independently from the verified block, for example by decoding the hex
`state_statement` returned by `native-verify … certificate` with the trusted
consensus genesis and decided value. The following command runs the native
recorder, builds the private tape, verifies it with the caller's pinned Cairo
program and original statement, then publishes the checked private file:

```sh
python3 bench/pq_forest/from_replay.py SUITE CAPTURE CHECKER PROGRAM AUDIT_INPUT EXPECTED_110 OUTPUT PROGRAM_PIN
```

The two suite-specific installed checkers use `--forest`. On any failure the
output file is left intact. The forest attests the state relation; the
independent transaction replay and finality checks still bind that statement
to a particular executed and decided block.

A fresh run of the product's `pvid_transfer_and_legacy_rejection` process test
prepared the same signed transaction independently on producer and replica,
replayed it from authenticated reads, committed it, and recovered its exact
audit input from replica storage. Those native wallet transfers generated four
writes apiece. The state check used 15,048 steps versus 220,588 on the original
product checker for BLAKE2s, and 15,180 versus 370,881 for BLAKE3. The private
forest tapes were 2,739 and 2,741 bytes. These are different transactions from
the frozen ten-write workload above. They used the candidate value identified
by the test. This process test does not create a voting quorum certificate.

funded-transfers.json contains each 110-byte statement, candidate value,
genesis and checker pins. funded-transfers.zip contains the corresponding
signed payload, package, historical audit bytes, authenticated reads, genesis,
configuration, block data and expected statement. Each suite subdirectory is
independently replayable with the native node executable:

```sh
NODE native-verify --genesis-dir pvid-chain --genesis-id GENESIS --height 1 --decided VALUE --package pvid-package replay chain.yaml block payload parent-reads audit-input --max-steps 50000000
NODE native-verify --genesis-dir pvid-chain --genesis-id GENESIS --height 1 --decided VALUE --package pvid-package audit audit-input --max-steps 50000000
```

Both commands require the genesis and value pins from the receipt. The first
replays execution, and the second emits the independently anchored public
output used by from_replay.py.

The native Perseverance exporter also constructs the tape directly in Rust
from the original planner's source inventory and new node plan. It serves
the `forest-witness` part on the existing `export-replay` CLI and
`perseverance_getReplayData` RPC. The six transfer/deletion/funded tapes are
byte-identical to the independent Python preimage encoder. The chunked RPC
witness and the independently verified certificate statement must be supplied
to the matching pinned checker. The wallet observer's `--rpc-forest` option
handles the download alongside `--state-only CHECKER PROGRAM PIN`.

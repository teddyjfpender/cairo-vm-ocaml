# Signed SHA2-128s fixture proof benchmark

Build the test-only example in Plonky3 at revision
`0d803737b681774186cd283b1fd2d8e493655c82`. Copy `bound_compression.rs`,
`account_binding.rs` and `round_rows.rs` to `sha256-air/examples/` and add
`postcard = { workspace = true, features = ["alloc"] }` to that package's
dev-dependencies. Build with `cargo build --release -p p3-sha256-air --features parallel --example bound_compression` for worker-count comparisons.
The example uses upstream FRI benchmark parameters.

With the Cairo Python dependencies installed, set VECTORS to the directory
holding the SLH devnet run vector and EXE to the compiled example.

```sh
python layer_statement.py "$VECTORS" --records-all > records.hex
python layer_statement.py "$VECTORS" --statement-all > statement.hex
tail -c 32 "$VECTORS/run.pub.der" > public.bin
"$EXE" prove proof.bin statement.hex public.bin "$VECTORS/run.msg.bin" "$VECTORS/run.sig.bin" < records.hex
"$EXE" verify proof.bin statement.hex public.bin "$VECTORS/run.msg.bin" "$VECTORS/run.sig.bin" < /dev/null
```

Verifier time begins in main and includes local file reads, raw-input binding,
table setup, proof decoding and verification. Statement generation, network
transfer and process startup are outside this interval. The native OxCairo
fixture benchmark measures warm signature verification with inputs in memory.

To exercise the native verifier and the OCaml implementation on the same
signed envelopes as the Perseverance Cairo reference, run the following
from the OxCairo checkout with the wallet Python dependencies installed.

```sh
python bench/slh_sha2/blakenet_invoke.py \
  ../perseverance/apps/wallet/perseverance _build/default/bench/slh_sha2/fixture.exe \
  --signed-fixtures ../perseverance/domains/execution/pq-blockifier/tests/fixtures/slh-sha2-128s
```

Each mode checks the signed digest, a digest with its top bit flipped, the
other suite's digest and a mutated signature. Times cover 200 warm in-memory
verifications. Across nine local runs the median native times were 74.1 µs
(BLAKE2s Invoke) and 72.7 µs (BLAKE3 Invoke). Replacing OpenSSL's update/final
with a single explicitly padded compression for FORS leaves and Merkle parents
gave 75.6 and 72.4 µs on the same inputs. The default code retains update/final.

The signed BLAKE2s wallet fixture uses 1,890 WOTS+ chain blocks out of
2,214 SHA-256 compressions. The BLAKE3 fixture uses 1,830 out of 2,154.
The fixture runner reports all seven layer counts. The independent
`layer_statement.py --records-all` reconstruction produced the same totals
and recovered both public roots. The remaining 324 blocks include 5 setup
blocks, 186 FORS blocks, 70 WOTS+ endpoint-list blocks and 63 XMSS path blocks.
At 839,995 gas per block, those 324 blocks alone account for 272,158,380
scheduled gas. A verifier targeting the current 100 million validation limit
needs to cover the non-chain hashes as well.

### Complete signed wallet fixtures

The external benchmark produced and separately verified a proof on each wallet
Invoke above. For each fixture, use the final 7,856 frame bytes as the raw
signature and hash the frame excluding its final 7,870 bytes with the wallet
suite to recover the signing digest. Use `wallet-public.bin` for the key.

| Fixture | Trace rows | Proof bytes | Prove | Standalone verifier, median of three |
| --- | ---: | ---: | ---: | ---: |
| BLAKE2s | 4,096 | 3,511,267 | 580 ms | 37.73 ms |
| BLAKE3 | 4,096 | 3,514,594 | 582 ms | 35.75 ms |

Both standalone verification runs rejected a one-bit change to the raw signing
digest with the original statement and proof. The trace width was 7,728 columns
in both runs. Proving time covers the proof construction call. Standalone
verification uses the separately supplied statement table and the upstream FRI
benchmark parameters described above. At these sizes and latencies, carrying
one such proof per Invoke would add substantial cost to acknowledgement.

### Portable checked wallet verification

Release builds of the parent and commit `882290f` ran both signed wallet
fixtures with OpenSSL disabled. For each suite the order was old, new, new,
old, old, new. Each invocation checked the signature and rejected a one-bit
signature change before timing 200 successful verifications. The median of
three batches per build includes WOTS+ builtin memory access and the
VM SHA-256 syscall memory interface for the remaining tweakable hashes.

| Signed fixture | Old µs/verification | Reused seed midstate µs/verification | Speedup |
| --- | ---: | ---: | ---: |
| BLAKE3 | 2,594.1 | 1,541.6 | 1.68× |
| BLAKE2s | 2,637.3 | 1,541.8 | 1.71× |

To reproduce, prepare each fixture as above with its original signing digest,
build `bench/slh_sha2/fixture.exe` with `dune build --profile release` and
`OXC_OPENSSL` unset, then run
`fixture.exe "$VECTORS" checked-syscall test/pq_blake3_vm/empty.json`.
The interval covers in-memory signature verification. Transaction admission,
gas metering and proof construction are outside the interval.

On an AArch64 target compiled with SHA2 instructions enabled and OpenSSL
disabled, the same interleaved checked-syscall comparison gave the following
medians. Both builds included the public-seed reuse above. The candidate used
Arm SHA2 instructions for arbitrary-state compression and fused WOTS+ chains.

| Signed fixture | OCaml compression µs | Arm SHA2 µs | Speedup |
| --- | ---: | ---: | ---: |
| BLAKE2s | 1,440.7 | 405.2 | 3.56× |
| BLAKE3 | 1,418.0 | 406.6 | 3.49× |

For direct in-memory verification on the same Arm SHA2 build without OpenSSL,
both modes use native WOTS+ chains. Moving the remaining seeded tweakable
hashes from OCaml block assembly (`fused`) to the Arm routine (`native`)
reduced the median from 138.9 to 109.7 µs for the BLAKE3 signed fixture and
from 129.4 to 110.7 µs for BLAKE2s. Each mode ran three interleaved batches
of 200 successful verifications with a signature-bit rejection control.
These calls bypass the VM builtin memory interface used in the preceding table.

The experimental execution layout `perseverance_slh_thash` accepts a
`pq_slh_thash` descriptor with seed, compressed-address and node-list
pointers, a node count (1, 2, 14 or 35), and 16 deduced output bytes.
The VM charges its byte-work budget for the seed block and all padded body
blocks. This budget is separate from Cairo gas. The layout rejects proof mode.

The `checked-all` fixture uses separate VM instances for the chain and
seeded-hash descriptors. Against `checked-syscall` on the same Arm build,
the median increased from 394.8 to 457.4 µs (BLAKE3) and from 401.6 to
459.0 µs (BLAKE2s). Each mode ran three interleaved batches of 200 valid
signatures plus a rejection control per invocation. This byte-per-cell
interface gave no host speedup on the measured workload.

In a three-way interleaved run, changing only input construction for both
descriptors from per-cell writes to bulk append (`checked-bulk`) reduced
BLAKE3 verification from 473.5 to 402.3 µs and BLAKE2s from 475.4 to
408.0 µs. The same run's interleaved syscall controls
measured 411.5 and 413.4 µs respectively. Each median covers three batches
of 200 valid verifications. The candidate still allocates two VMs and
validates the same Cairo byte cells during deduction. The comparison
isolates host input construction across both descriptors.

The execution-only `perseverance_slh_sha2` layout composes both descriptors
in one VM with a shared work limit. On the same bulk-loaded wallet fixtures,
`checked-combined` reduced median in-memory verification from 407.4 to
369.4 µs for BLAKE3 and from 402.6 to 375.2 µs for BLAKE2s versus
`checked-bulk`. Both modes ran three interleaved batches of 200 verifications.
The combined mode shares the input segment and seed pointer across both
builtins. The benchmark exercises descriptor deduction from the host.

### Reconstructing the verifier table

The verifier can reconstruct the table from the public key, message, signature
and a sparse list of intermediate row outputs. Row indices are strictly
increasing and omitted outputs are zero. The signature schedule supplies the
block inputs and initial states. The verifier commits the reconstructed table
and checks the original proof against it.

Generate the sidecar with `python compact_statement.py statement.hex compact.bin`
and replace `verify proof.bin statement.hex` with `verify-compact proof.bin compact.bin`
in the verification command above. The same proof accepted both representations.

| Fixture | Text table bytes | Compact bytes | Median compact verifier time |
| --- | ---: | ---: | ---: |
| BLAKE2s | 568,998 | 8,672 | 34.27 ms |
| BLAKE3 | 553,578 | 8,604 | 32.66 ms |

Times include setup and verification over three runs per fixture. On each,
the verifier rejected individual bit changes to the sidecar, both public-key
halves, the message and three signature positions. This reduces supplemental
table transport; the roughly 3.5 MB proof remains the dominant payload.

### Proof payload attribution

Set `SLH_PROOF_SIZE_PROFILE=1` when running either verifier to print the
serialized opening sizes after verification. Both wallet proofs contained
3,091,501 bytes of queried trace row values. The 100 queries each open 7,728
four-byte field elements (3,091,200 bytes before framing). This one field
accounts for about 88% of either proof. The out-of-domain evaluations took
248,556 bytes in each proof. All three input authentication multiproofs
together took 64,189 bytes for BLAKE3 and 62,695 bytes for BLAKE2s.

With zstd levels 1, 3 and 9, the smallest BLAKE3 result was 3,478,546 bytes
(level 3, down 1.03%). BLAKE2s reached 3,507,665 bytes at all three levels
(down 0.10%). Every decoded payload matched the source and verified against
the compact statement. At level 3 the median elapsed times from launching the
decoder to verifier process exit were 40.52 and 41.19 ms respectively over
five runs, including local file output. A narrower SHA-256 trace targets the
dominant cost while retaining the query count used for these measurements.

The same size profile compares each trace column across the complete 100-query
opening. On both fixtures all 7,728 columns were distinct and none was
constant. Transposing the 3,091,200 raw value bytes to column-major order
and applying zstd level 3 produced 3,091,282 bytes on each fixture.
Dictionary encoding repeated columns therefore offers no reduction here.

With `SLH_CHECK_ROUND_ROWS=1` the prover also projects each original witness
row into four rows of sixteen rounds and reconstructs all 7,728 original
values. This passed on both complete wallet fixtures including trace padding.
Each group carries the input state, four preceding A/E chain entries and the
sixteen preceding schedule words used by the recurrence.

The projected shape is 16,384 × 2,864, requiring 179 MiB for the field cells
alone versus 120.75 MiB in the original shape. At 100 queries this would give
1,145,600 raw queried trace bytes versus 3,091,200, assuming the same opening
scheme. The experiment streams the projection and still proves the original
AIR. The projected shape needs its own round, boundary, padding and
cross-compression binding constraints before proof bytes or prover RSS can
be measured for it.

The projection check now also evaluates 784 carry equalities at each of
the three internal row boundaries. They cover 16 input-state limbs, the
four trailing A and E words (256 bits), and all 16 preceding schedule
words (512 bits). A verifier-owned periodic selector disables these
equalities after the fourth row. Both padded wallet traces passed the AIR
constraint checker. The focused `rejects_broken_carries_at_each_internal_boundary`
test rejected separate changes in each of the four carried regions at all
three boundaries. This checks continuity within a compression; the complete
narrow SHA and signature-binding proof is still pending.

### Signed proofs with sixteen rounds per row

Use `prove-rounds` in place of `prove` with the full statement and records,
then `verify-rounds` in place of `verify-compact` with the compact sidecar.
Both paths use the benchmark FRI configuration above. The prover builds the
original witness, projects it, and proves the four-row layout. The standalone
verifier reconstructs its fixed table from the raw signed inputs and sidecar.
The constraints bind the first group's block and initial state, the last
group's output, and the state or truncated-node links to the next compression.

| Signed fixture | Wide proof bytes | Narrow proof bytes | Narrow prove | Standalone verification |
| --- | ---: | ---: | ---: | ---: |
| BLAKE3 | 3,514,594 | 1,489,565 | 1.508 s | 28.95 ms |
| BLAKE2s | 3,511,267 | 1,490,950 | 1.517 s | 28.13 ms |

Prove measures one proof construction call per fixture. Verification is the
median of three invocations including input reads and fixed-table setup.
Peak process RSS for generation, proving and verification together was
1,497,661,440 bytes on BLAKE3 and 1,497,497,600 bytes on BLAKE2s.
On each suite standalone verification rejected individual bit changes to
proof, sidecar, public key, signing digest and signature. These experimental
parameters and constraints have no independent security qualification.

Generating the wide witness in batches of at most 64 compressions and
copying contiguous ranges into the narrow witness produced byte-identical
proofs on both fixtures. Peak RSS in a fresh process fell to 1,375,191,040
bytes for BLAKE3 and 1,368,817,664 for BLAKE2s. Narrow witness construction
took 15.1 and 15.4 ms respectively. Proof construction still took 1.52 and
1.51 seconds, so witness generation was under 1% of the measured total.

### Parallel prover and stage timings

Build the same example with `--features parallel` and set
`RAYON_NUM_THREADS=8` for the eight-worker run. The local machine had 14
physical cores. Each entry below is one timed construction call on the same
signed fixture. All narrow proofs at four, eight and fourteen workers were
byte-identical to their serial counterpart and passed verification.

| Fixture | Narrow serial | 4 workers | 8 workers | 14 workers | Wide at 8 workers |
| --- | ---: | ---: | ---: | ---: | ---: |
| BLAKE3 | 1,563 ms | 507 ms | 401 ms | 407 ms | 135 ms |
| BLAKE2s | 1,547 ms | 505 ms | 402 ms | 411 ms | 136 ms |

Wall-clock probes around the pinned uni-stark prover calls attributed the
eight-worker BLAKE3 time to quotient-domain trace and preprocessing
evaluations (187 ms), trace commitment (105 ms), constraint evaluation
(65 ms), openings (19 ms), and quotient commitment (4 ms). The same stages
took 188, 104, 64, 19 and 4 ms on BLAKE2s. Times exclude witness generation.

The opt-in `prove-rounds-4x` and `verify-rounds-4x` pair commits a
fourfold low-degree extension, matching the quotient domain. The standard
rounds pair uses a twofold extension. Both retain 100 FRI queries. With
eight workers, three interleaved runs per configuration gave these medians:

| Fixture | Prove, 2× → 4× | Peak process RSS, 2× → 4× | Proof bytes, 2× → 4× |
| --- | ---: | ---: | ---: |
| BLAKE3 | 404 → 298 ms | 1.395 → 1.018 GB | 1,489,565 → 1,530,012 |
| BLAKE2s | 401 → 297 ms | 1.392 → 1.017 GB | 1,490,950 → 1,532,182 |

The verifier selects the same explicit mode used to produce its proof.
This benchmark varies a protocol parameter and does not establish deployment
security or node acceptance.

### One proof for two wallet signatures

The round modes accept repeated groups of statement, public key, digest and
signature paths. Supply the witness-record streams in that same order when
proving. Each group independently reconstructs its signature schedule and
binds the final public root; padding begins after the last group. The fixture
pair uses the BLAKE3 and BLAKE2s signing digests in that order as a signature
workload, without constructing a block on either network.

| Extension | Two standalone proof bytes | One joint proof | Joint prove | Joint verification |
| --- | ---: | ---: | ---: | ---: |
| 2× | 2,980,515 | 1,530,328 | 770 ms | 24.23 ms |
| 4× | 3,062,194 | 1,578,034 | 588 ms | 30.06 ms |

Construction is one run at eight workers. Verification is the median of
three fresh invocations. Both verifiers rejected dropping the second wallet,
reversing their order, or substituting the first wallet for the second.
Sizes exclude the two compact sidecars, which are needed in either case.

On the two pinned wallet Invoke frames, retaining the SHA-256 midstate for
the last validated public seed in each VM reduced checked-combined verification
from 562.65 to 505.90 µs (BLAKE2s) and from 558.40 to 502.95 µs (BLAKE3).
These are medians of six release process means of 200 verifications each.
Baseline and candidate ran in alternating order on the same host against
identical frames. Both binaries passed the altered digest, key and signature
cases. The work limit still charges for the seed block on every instance.
The measurement covers the in-memory equation with checked hash builtins.

### Packed-context applied transfer signatures

On the two height-one V2 account receipts from Perseverance commit
`a67a61774`, the compact verifier can borrow intermediate outputs from
its immutable sidecar and assemble one padded SHA block per WOTS chain.
The round index is the only address byte that changes inside a chain.
After the first round, the linked input field in the statement is zero.
The reconstructed rows matched the independent Python statement byte for byte
on both applied signatures, and the rebuilt verifier accepted the original
4× proofs and rejected an altered signature on each suite.

Paired release measurements used three interleaved batches of 200
reconstructions per implementation. BLAKE3 fell from 333.64 to 89.40 µs,
and BLAKE2s from 325.82 to 89.09 µs. Three separate process measurements
per implementation showed no overall verifier speedup: BLAKE3 medians
were 42.25 and 43.29 ms, BLAKE2s 42.33 and 42.88 ms. These timings use
the same default release build flags for each side of the comparison.

### Worker scaling on applied V2 account signatures

The package's default features omit parallel execution. Build with
`--features parallel` before setting `RAYON_NUM_THREADS`. Set
`SLH_VERIFY_TIMINGS=1` to report input binding and configuration,
preprocessed-table commitment, proof read, postcard decode and verification
after setup. The verifier recomputes the table commitment for each signed
statement. Both the statement and proof were identical across worker counts.

| Verifier workers | BLAKE3 total | BLAKE2s total |
|---:|---:|---:|
| 1 | 44.12 ms | 44.50 ms |
| 2 | 30.22 ms | 29.99 ms |
| 4 | 22.96 ms | 22.98 ms |
| 8 | 20.19 ms | 20.31 ms |

Each timing is the median of three independent processes with the same
release executable and fourfold extension. From one to eight workers,
setup fell from 31.91 to 8.62 ms on BLAKE3 and 32.16 to 8.57 ms on BLAKE2s.
The eight-worker post-setup verification medians were 10.40 and 10.66 ms.
Median BLAKE3 proof construction fell from 1.521 s to 297.6 ms.
Median BLAKE2S proof construction fell from 1.527 s to 297.0 ms.
All twelve regenerated proofs matched their saved per-suite proof bytes.

### CPU tuning and proof size controls

With eight workers on an Apple M4 Max, six interleaved standalone verification
runs per release build gave BLAKE3 medians of 20.58 ms (default) and 20.91 ms
(`-C target-cpu=native`). BLAKE2s medians were 20.74 and 20.65 ms.
Both compiler configurations already enabled NEON and SHA3. All invocations
verified the same saved fourfold-extension proofs.

Set `SLH_PROOF_SIZE_PROFILE=1` on `verify-rounds-4x` to report each input
opening batch's serialized values and authentication bytes. The first batch
alone contained 1,145,901 bytes of queried row values on each applied transfer
(100 queries). That is 75.5% of the BLAKE3 proof and 74.8% of the BLAKE2s
proof. Zstandard levels 1, 3 and 9 each round-tripped both proofs exactly.
The smallest sizes observed were 1,509,240 and 1,518,969 bytes respectively,
saving less than 1% on either proof. These results prioritize reducing
the opened trace width at fixed verification parameters.

### Reusing first-phase schedule columns for the preceding digest

The first sixteen rounds read the message block directly, leaving the
previous-schedule columns free in that phase. The four-row layout now puts
the preceding compression's 256 digest bits there. Final feed-forward,
digest bitness, public-output and next-compression link constraints read
those cells on the following row. Generation shifts the slice after padding,
including the cyclic boundary. The round-layout proof format changes with
the trace commitment. The prior verifier at `98c9f45` reads its saved proofs.

On both applied V2 transfers the trace shrank from 2,864 to 2,608 columns
at the same height, 100 queries and fourfold extension. The first opening
batch's queried values fell from 1,145,901 to 1,043,501 bytes.

| Suite | Previous proof | New proof | Previous prove | New prove |
|---|---:|---:|---:|---:|
| BLAKE3 | 1,517,759 bytes | 1,410,714 bytes | 298.10 ms | 281.43 ms |
| BLAKE2s | 1,531,209 bytes | 1,412,055 bytes | 299.41 ms | 277.39 ms |

Construction times are medians of three interleaved eight-worker runs per
layout. Each run reproduced its layout's saved bytes. Both new proofs
verified independently and rejected a changed signature. Five constraint
tests passed, including a digest-bit mutation at every compression boundary
in a three-compression fixture with one padding compression.

The same column reuse also reduced joint signature proofs. The first two
rows below use the two ordered Invokes from each applied diagnostic block.
The last row combines one applied V2 transfer from each network as an
external batching experiment. Each comparison uses the same statements,
eight workers, 100 queries and fourfold extension.

| Signed workload | Previous bytes | New bytes | Previous prove | New prove | Previous verify | New verify |
|---|---:|---:|---:|---:|---:|---:|
| BLAKE3 block, two Invokes | 1,569,894 | 1,458,808 | 579.00 ms | 542.27 ms | 30.92 ms | 29.53 ms |
| BLAKE2s block, two Invokes | 1,575,500 | 1,465,910 | 580.59 ms | 541.43 ms | 30.72 ms | 30.21 ms |
| Two independent V2 transfers | 1,566,559 | 1,451,773 | 579.41 ms | 542.05 ms | 29.71 ms | 29.54 ms |

Times are medians of three interleaved runs per layout, with a separate
process for verification. Dropping the second input, reversing order and
substituting a duplicate first input each failed verification on all three
workloads. Sizes exclude the compact sidecar required for each input.

### Arm SHA2 message schedule on applied account signatures

On an Apple M4 Max, Apple Clang 17 compiled the sixteen groups of four
SHA-256 rounds with a loop over the four rotating message vectors. Fully
unrolling that outer loop makes each vector index constant. A C replay
of the Arm compression routine checked every output word against the
saved compression records from both applied packed V2 signatures.

| Applied signature | Blocks per pass | Previous ns/block | Unrolled ns/block |
|---|---:|---:|---:|
| BLAKE3 transfer | 2,064 | 26.46 | 16.33 |
| BLAKE2s transfer | 2,109 | 26.58 | 16.35 |

Each value is the median of seven batches of 200 passes, alternating
measurement order. Both kernels used the same compiler and flags
(`-O3 -mcpu=native`), arbitrary input states, 64-byte message blocks and
eight-word output comparison. Timing covers independent compression
records. It excludes signature parsing, VM dispatch, proving and RPC.

Rebuilding the release verification fixture before and after the same change
also reduced time for the complete SHA2-128s signature. The native path runs
the host verifier. The checked path builds a VM and deduces WOTS chain and
seeded hash outputs through its two descriptors. Both reconstruct the public
root from the 7,856-byte signature and full transaction digest.

| Applied packed transfer | Native before | Native after | Checked before | Checked after |
|---|---:|---:|---:|---:|
| BLAKE3 | 106.3 µs | 74.4 µs | 296.9 µs | 255.2 µs |
| BLAKE2s | 106.3 µs | 75.3 µs | 299.5 µs | 259.4 µs |

Each median covers seven interleaved processes per build and mode, each
timing 200 verifications. Each process also checked rejection of a damaged
signature before timing. Both modes on both suites separately rejected
changes to the public seed, public root, message and last signature byte.
The release install target and WOTS descriptor tests passed. The checked
fixture drives VM deduction from the host. The result excludes Cairo
account execution, transaction admission, receipt gas and proof generation.

A four-second, one-millisecond sampling profile of the checked BLAKE3
verification found the OCaml write barrier, builtin deduction and cache
insertion among the busiest functions. The checked descriptors now copy
address and node bytes into the seeded hash input buffer and write the
sixteen digest bytes into the builtin output cache after reserving its
capacity once. Input validation, access marking and instance work charges
still occur during deduction.

| Applied packed transfer | Checked before | Checked after |
|---|---:|---:|
| BLAKE3 | 259.7 µs | 233.1 µs |
| BLAKE2s | 269.2 µs | 246.2 µs |

Both release builds include the unrolled Arm schedule. Each timing is the
median of fifteen interleaved processes running 200 complete verifications
with the combined descriptor layout. Each process also rejected a changed
signature. Set `OXC_SLH_ITERATIONS` to a positive count when a longer
sampling window is needed.

### Executing one WOTS layer as Cairo instructions

`layer_statement.py VECTORS --builtin-layer` emits a Cairo program for
the first WOTS layer of that fixture. Compile with `--cairo_path
bench/slh_sha2` and execute under the secure `perseverance_slh_sha2`
layout. The generator derives the layer message from the FORS paths.
Cairo derives the 35 chain digits and checksum, executes 35 WOTS
descriptors, copies their endpoints into ordinary VM memory, and uses
one seeded hash descriptor to compress the 35 endpoints. It checks all
16 resulting bytes against the independent hashlib computation.

| Applied packed transfer | Software Cairo chain check | OxCairo checked descriptors |
|---|---:|---:|
| BLAKE3 | 447,317 steps | 4,412 steps |
| BLAKE2s | 421,753 steps | 4,412 steps |

The software program checks each endpoint and finalizes the compression
table using bitwise constraints. The execution-only layout deduces those
compressions in native code and checks the compressed public key. These
are interpreter step counts on the same chains, with different verification
mechanisms. Neither number is a block proof cost or a full account receipt.
Copying each fixed-size endpoint directly used 1,995 fewer steps per layer
than calling Cairo memcpy for each chain. Both V2 fixtures rejected an
incorrect final public-key byte.

### Cairo execution from FORS leaves to the complete public root

Run `checked_tree.py VECTORS > tree.cairo`, compile with `--cairo_path
bench/slh_sha2`, then execute with `--layout perseverance_slh_sha2
--print_output --stats`. The generated program binds one fixed wallet
fixture. Python evaluates the SHA-256 message digest and derives its tree,
leaf and FORS indices at generation time. Cairo computes all 14 FORS roots,
compresses them into the first layer message, derives every WOTS digit and
checksum from that message or the preceding layer's root, and traverses
all seven nine-level XMSS paths. It asserts and outputs the final 16 bytes.

Both applied packed transfers took 67,076 VM steps and reproduced the
wallet root `7ff40db839a1a8f7ff9973a1ddd8dd82`. The initial implementation
used 129,160 steps. Fixed-width copies and reading seeded hash results
directly from the builtin removed 62,084 steps. For each suite, regenerated
fixtures with independent mutations of the message, FORS secret, first
WOTS signature element, last XMSS sibling and expected root failed the
Cairo root assertion. These measurements cover fixture-specialized
execution. A generic account still needs runtime message hashing and
address derivation, transaction and state binding, and a proof layout.

### One runtime program for both SHA2-128s signatures

`runtime_tree.cairo` derives the FORS and XMSS addresses from input bytes
on every invocation. The OCaml runner checks input lengths and computes
FIPS 205 H_msg from R, PK and the 32-byte transaction digest with the empty
context. It supplies PK, H_msg and the remaining signature bytes through
one byte segment. Cairo extracts the indices, traverses every path and
checks the final root against PK.root. The runner also checks the public
output after secure finalization. The program is identical for both suites.

```sh
cairo-compile bench/slh_sha2/runtime_tree.cairo --cairo_path bench/slh_sha2 \
  --no_debug_info --output runtime_tree.json
dune build --profile release bench/slh_sha2/runtime_verify.exe
tail -c 32 "$VECTORS/run.pub.der" > public.bin
_build/default/bench/slh_sha2/runtime_verify.exe runtime_tree.json \
  public.bin "$VECTORS/run.msg.bin" "$VECTORS/run.sig.bin"
```

Encoding the eight tree bytes once per layer and exploiting the fixed-width
address fields reduced the generic program from 390,717 to 108,207 steps on
each applied V2 signature. Median VM execution including input assignment,
secure finalization and output comparison took 1.447 ms for BLAKE3 and
1.450 ms for BLAKE2s over eleven processes per fixture. The timer excludes
program loading, H_msg, initialization and startup. Independent changes
to the public seed, public root, transaction digest, R, first FORS secret,
first WOTS signature element and final XMSS sibling were rejected in both
suites with the same compiled program. This harness takes its public key
from a file. Validator admission needs the key and class from the parent
state, and the execution-only layout has no proof-mode acceptance.

The execution-only runtime verifier now splits the WOTS leaf index once per
hypertree layer and encodes the fixed zero index directly for all 35 chain
addresses. On both signed Invoke fixtures the step count fell from 108,207
to 100,730. Across 16 alternating process pairs per fixture the median VM
timer moved from 1,519 to 1,444 microseconds for BLAKE3 and from 1,542.5 to
1,438 for BLAKE2s. Changing the final byte of each public key, signing digest,
or signature independently caused rejection in all six cases. This timer
covers VM execution and secure finalization, excluding input setup and H_msg.

### BLAKE3 Merkle commitments for the SHA-256 signature proof

To reproduce this test-only configuration, add `blake3-mmcs = []` under
the example package's features and `p3-blake3 = { path = "../blake3" }`
under dev-dependencies. Build the example with `parallel,blake3-mmcs`.
Prove with `prove-rounds-4x` and check the compact statement in a separate
process with `verify-rounds-4x`. The switch changes the hash for Merkle
leaves and binary parents. Both configurations use the Keccak transcript,
100 FRI queries, 32-byte Merkle digests and identical SHA-256 constraints.

On the two applied packed transfers, four alternating pairs per suite at
eight Rayon workers gave the following medians. Proving times the proof
construction call. Verification includes process-side file reads, account
binding, verifier setup, proof decoding and checking.

| Signed transfer | Merkle hash | Prove (ms) | Verify (ms) | Proof bytes |
|---|---|---:|---:|---:|
| BLAKE3 | Keccak | 281.73 | 21.31 | 1,410,714 |
| BLAKE3 | BLAKE3 | 250.60 | 18.11 | 1,373,669 |
| BLAKE2s | Keccak | 279.97 | 21.22 | 1,412,055 |
| BLAKE2s | BLAKE3 | 248.85 | 18.30 | 1,379,173 |

Both BLAKE3-Merkle verifiers rejected a one-bit change to the signing digest.
The two proof encodings serialize Merkle digests differently, and the
commitments determine the sampled rows. Sizes apply to these instances.
This external Plonky3 experiment uses its pinned workspace's BLAKE3
implementation. It measures a standalone SLH proof, outside the node gas
meter and the block prover.

The runtime Merkle path now carries the two encoded leaf bytes unchanged
through all levels. This removes the repeated division by 256 for the
keypair address and takes the signed-transfer fixtures from 100,730 to
93,016 steps. The WOTS verifier then splits each of the 16 message bytes
directly into its high and low base-16 digits, accumulating their checksum
in the same pass. Its input bytes come from the checked hash output. This
eliminates packing a 128-bit intermediate and reduces the count to 88,592
steps for each fixture.

Across 24 alternating process pairs per suite, median VM time fell from
1,391 to 1,311 microseconds for BLAKE3 and from 1,383.5 to 1,306.5 for
BLAKE2s. The runner accepted six additional OpenSSL signatures on distinct
digests under a freshly generated key. Both transfer fixtures rejected
independent bit changes to the public seed, root, digest, signature
randomizer, first FORS secret, first WOTS element and final XMSS sibling.
These are execution-only measurements under the existing SLH layout.

### Parallel SHA witness projection

The four-row layout now projects independent batches of 64 compressions into
disjoint trace slices and copies padding rows in parallel. The digest shift
still runs after all rows are ready, including the cyclic boundary. Each
active batch can hold its own temporary wide trace (about 1.9 MiB for a full
64-compression batch in BabyBear).

For the same BLAKE3 Merkle configuration and eight workers, six alternating
baseline/candidate pairs per transfer produced byte-identical verified proofs
in every pair. Median witness generation fell from 16.68 to 11.41 ms on the
BLAKE3 transfer and from 16.34 to 11.53 ms on BLAKE2s. The respective total
in-process times, including proof construction and checking, fell from
285.21 to 281.58 ms and from 284.98 to 279.53 ms. Proof construction itself
still took roughly 247 ms on each fixture.

### Transform choice for the proof construction call

On the same applied SLH transfers, the external prover now evaluates its
polynomials using Plonky3's small-batch radix-two transform. Each candidate
was paired with Bowers for six alternating runs per suite, holding the AIR,
inputs, transcript, BLAKE3 Merkle commitments, fourfold extension, 100 queries
and eight-worker configuration fixed. Each pair constructed and verified
byte-identical proofs.

| Transform | BLAKE3 construction (ms) | BLAKE2s construction (ms) |
|---|---:|---:|
| Bowers, control paired with small-batch | 251.59 | 250.21 |
| Small-batch | 194.82 | 193.33 |
| Parallel decimation in time | 214.21 | 212.40 |
| Montgomery recursive | 305.01 | 305.36 |

Median total time including generation, construction and checking fell from
286.75 to 230.17 ms on BLAKE3 and from 282.52 to 224.26 ms on BLAKE2s.
A separate single-run comparison also reproduced the Bowers proof bytes
for both transfers with the wide SHA layout and its twofold extension.

### Construction profile and worker scaling

For opt-in phase timings add `slh-profile = []` to the example package's
features and `tracing-subscriber = { workspace = true, features = ["fmt", "env-filter"] }`
to its dev-dependencies. Build the example with `parallel,blake3-mmcs,slh-profile`
and set `SLH_PROVER_SPANS=1`. Closing spans are printed on standard error.

At eight workers the BLAKE3 and BLAKE2s trace commitments took 90.8 and
92.8 ms respectively, including 26.4 and 26.3 ms building the Merkle tree.
Both extended trace matrices had 65,536 rows and 2,608 field columns.
Quotient evaluation took 59.4 and 64.1 ms, quotient commitment 1.66 and
1.76 ms, and openings 27.2 and 26.6 ms. These are single instrumented
observations; nested Merkle time is included in trace commitment.

With logging off, five runs per worker count rotated execution order on each
signed transfer. Median proof construction time in milliseconds was:

| Workers | BLAKE3 | BLAKE2s |
|---:|---:|---:|
| 4 | 328.86 | 327.07 |
| 8 | 194.97 | 191.82 |
| 10 | 169.60 | 168.87 |
| 12 | 168.16 | 167.04 |
| 14 | 164.89 | 162.49 |

Every proof verified and matched the saved eight-worker proof bytes for
its suite. On this otherwise locally benchmarked M4 Max, fourteen workers
improved construction by about 15% relative to eight. Co-located validator
latency and contention were outside the measurement.

### Three distinct signatures under one commitment

Run `RAYON_NUM_THREADS=14 python3 bench/slh_sha2/compare_batch.py EXE DIR0 DIR1 DIR2`
to compare three independent proofs with one joint proof. Each directory
supplies records, statement, compact sidecar, public key, signing digest
and signature. The script rotates execution order and separately verifies
each proof. Each suite below combines two Invokes from one applied diagnostic
block with a third applied packed transfer from another genesis. This tests
signature aggregation across distinct digests, without asserting they form
a valid three-transaction block.

| Suite | Padded compression slots, separate → joint | Construction (ms) | Verification (ms) | Proof bytes |
|---|---:|---:|---:|---:|
| BLAKE3 | 12,288 → 8,192 | 487.51 → 311.69 | 49.43 → 23.21 | 4,131,183 → 1,418,481 |
| BLAKE2s | 10,240 → 8,192 | 415.70 → 307.69 | 48.17 → 23.32 | 4,103,107 → 1,419,057 |

Separate times sum the three individual medians. Joint times are medians
of three runs. Each compression takes four trace rows. The BLAKE2s inputs
contained 2,169, 1,974 and 2,109 compressions, so the middle signature
already fit in 2,048 slots on its own. The three BLAKE3 inputs each exceeded
that boundary. Both joint proofs rejected reordered, omitted and duplicated
inputs. The proof byte counts exclude the same three compact sidecars on
both sides. Waiting to form a batch and submitting a block are outside the
timers.

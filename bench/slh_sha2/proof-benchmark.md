# Signed SHA2-128s fixture proof benchmark

Build the test-only example in Plonky3 at revision
`0d803737b681774186cd283b1fd2d8e493655c82`. Copy `bound_compression.rs` and
`account_binding.rs` to `sha256-air/examples/` and add
`postcard = { workspace = true, features = ["alloc"] }` to that package's
dev-dependencies. Build with `cargo build --release -p p3-sha256-air --example bound_compression`.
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

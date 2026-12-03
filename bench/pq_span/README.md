# Perseverance byte-span execution experiment

Two fixed execution layouts hash a domain prefix and payload in place. The VM validates each input byte and charges each message against a work budget before returning its full 32-byte digest. See [the ABI and bounds](../../src/pq/BYTE_SPAN.md).

The results below describe the initial byte-span checkpoint `40aedd4`. The [fixed-width copy experiment](structural/README.md) measures the further changes on this branch.

The workloads use the same signed declaration of a 185,450-byte Sierra class or the frozen transfer for each suite. The software comparison uses the four-word checked Cairo program. Both executions must emit the independently supplied public statement. The transaction check covers signed fields, class identity and the SHA3-384 envelope. Signature verification is outside this timing. The state check covers the authenticated writes and trie update.

| Check | BLAKE2s software steps | BLAKE2s span steps | BLAKE3 software steps | BLAKE3 span steps |
| --- | ---: | ---: | ---: | ---: |
| Source identity | 1,409,492 | 504 | 5,771,496 | 504 |
| Declaration transaction | 4,034,582 | 1,693,667 | 8,407,782 | 1,693,665 |
| Declaration state | 5,415,582 | 266,204 | 25,342,979 | 239,062 |
| Transfer state | 566,265 | 473,862 | 924,048 | 473,812 |

The validation receipt contains all fifteen alternating pairs per workload, median paired speedups, byte and hash-call counts, and SHA-256 hashes of the input, public statement, programs and exported digest records. The VM timer includes input loading by the hint. The outer process timer also includes program loading and process startup. A source-identity invocation processes 185,479 bytes even though the Cairo trace contains only 504 steps. The discarded input profile fails inside Cairo on all three program entry points in both suites. A changed final public transaction byte also fails in each suite.

For the BLAKE3 transfer, 60,566 steps remain in memcpy, 41,720 in trie prefix checks, 39,806 in byte validation and 39,012 in unsigned division. For the BLAKE3 declaration transaction, byte validation consumes 813,333 steps and SHA3 pack5/pack25 another 671,912. The VM implements these new layouts for execution only. Proving this ABI requires a verifier binding every span to Cairo memory and enforcing the matching hash relation.

## Reproduction

Use the OxCaml switch and the matching Perseverance checkout. Build the runner with dune build bench/pq_state/audit.exe. Supply the generated Cairo binding directory from the four-word pq-snos build and the same input and public statement as the stock run. Each compile output directory must be new. The transaction case is named transactions in the compiler.

```sh
python3 bench/pq_span/compile.py blake3 state "$perseverance" "$bindings" "$span_build" --compiler "$cairo_compile"
vm=_build/default/bench/pq_state/audit.exe
python3 bench/pq_span/compare.py "$vm" "$software_program" "$span_build/program.json" "$input" "$expected"
"$vm" "$span_build/program.json" "$input" "$expected" 200000000 pcs.bin compressions.bin spans.bin
python3 bench/pq_span/check_records.py blake3 spans.bin
```

Repeat with blake2s, and with the source and transactions entry points for declaration coverage. The independent record checker uses Python hashlib for BLAKE2s and the blake3 package for BLAKE3. The 131 calls in each transfer cover 14,690 bytes. The declaration state covers 848,355 bytes over 63 calls with BLAKE3 and 849,119 bytes over 67 calls with BLAKE2s. The four transaction calls in each suite cover 185,890 bytes.

## Checked bulk byte extraction

This branch copies checked byte cells from a bounded segment into the digest buffer in one native call per span. The scanner accepts exactly the VM's 256 canonical byte encodings and returns the offset of the first invalid cell. Pointer and extent checks, work charging, cache behavior, read tracking and secure finalization use the same implementation as the parent branch.

Across 31 alternating pairs with both VMs built in the release profile, the large source identity ran 1.20× faster in both suites relative to commit 40aedd4. Declaration state execution improved 1.17× in each suite. The frozen transfer ratios were 1.005× for BLAKE2s and 1.012× for BLAKE3. Guest counts and output bytes were identical on all six comparisons. The [VM timings in seconds](scan-timings.json) include input loading and secure finalization. To repeat, pass the same span program for both program arguments of compare.py and add `--experimental-vm "$updated_vm" --pairs 31`.

The [empty-node table experiment](empty/README.md) compares full and partial fixed-suite program data, including exhaustive checks and cold-loading costs.

The [checked trie lookup experiment](lookup_checks/README.md) measures a constrained candidate key and verifies full identity checks, absence and source admission.

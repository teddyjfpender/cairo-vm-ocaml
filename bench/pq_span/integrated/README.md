# Combined fixed-suite OxCairo experiment

The measured implementation is local commit `4ef581f`. These measurements use four-word stock Cairo and the experimental program on the same release-build OxCairo runner. Both consume the same private inputs and require the same independently supplied public bytes. The experiment combines checked native byte extraction, the two-span BLAKE builtin, fixed-width state copies, and checked SHA3-384 envelope packing. It uses the existing Keccak permutation and preserves the signed wire format.

| Stage | BLAKE2s stock steps | BLAKE2s combined steps | BLAKE2s VM speedup | BLAKE3 stock steps | BLAKE3 combined steps | BLAKE3 VM speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Source identity, 185,479 framed bytes | 1,409,492 | 178 | 9.20× | 5,771,496 | 178 | 59.82× |
| Declaration transaction and signed envelope | 4,034,582 | 738,283 | 4.00× | 8,407,782 | 738,281 | 11.37× |
| Declaration state | 5,415,582 | 225,777 | 6.75× | 25,342,979 | 201,179 | 58.32× |
| Frozen transfer state | 566,265 | 402,134 | 1.31× | 924,048 | 402,344 | 2.87× |

The source row is already included in the declaration transaction. Adding the transaction and state checks gives 964,060 steps for BLAKE2s and 939,460 for BLAKE3. Against the original 38,441,317 and 95,958,009 steps, those two stages together improved 39.87× and 102.14×. The frozen transfer improved 9.64× and 19.97× over its respective original state counts. Signature verification, class compilation and full block proving are separate workloads.

Each timing ratio is the median of 15 alternating pairs. Peak improvements reported in VM seconds include the hint that loads the host input and secure finalization. The [raw data](validation.json) also include cold process measurements, guest counts, span bytes and SHA-256 hashes of both programs, input, output and exported transcript. For declaration state the median complete-process speedups were 2.81× for BLAKE2s and 18.25× for BLAKE3. Each of the eight experimental runs exported a byte-identical span tape to the original implementation at 40aedd4. Every transaction and state public byte matched. Each suite also passed nine independent wallet controls and rejected the surplus byte case. All 48 malformed-cell probes failed on the combined transaction programs.

Use the [compilation and comparison commands](../README.md) for all three entry points, passing `--checked-envelope` when compiling transactions and supplying a fresh output directory per suite and entry point. Use cairo-compile 0.14.3a3 and the four-word pq-snos Cairo bindings. Build the VM with `dune build --profile release @runtest @install bench/pq_state/audit.exe bench/pq_envelope/fault.exe`. The [envelope checks](../../pq_envelope/README.md) describe the signed wire and fault fixtures. Cairo guest instructions and elapsed VM time cover different costs. The experimental native layouts support execution only.

To rebuild all programs, verify the pinned fixture identities and replay all eight cases from the two checkouts, run the following in OxCairo with the named compiler on PATH. The final argument selects a new output directory. Change `--pairs 1` to `--pairs 15` for the timing protocol.

```sh
python3 bench/pq_span/integrated/replay.py "$perseverance" "$bindings" "$new_output" --pairs 1
```

In the BLAKE2s transfer, the remaining prefix scan consumed 41,251 instructions, byte validation 39,806 and unsigned division 39,012. Their sum alone is 120,069, compared with a 38,746-step budget for 100× over the original BLAKE2s transfer. The corresponding BLAKE3 budget is 80,356 steps. Reaching those budgets requires changes to the trie witness search or its Cairo representation as well as hashing.

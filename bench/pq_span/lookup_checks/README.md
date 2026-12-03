# Checked trie record lookup

The state compiler's optional `--lookup-key` derives a one-cell candidate
key whenever Cairo admits a witness record or creates a trie node:
`256 * kind + digest[0]`. The internal derived record grows from six to
seven cells. Wire encodings, admission ordering and duplicate rejection
continue to use the same canonical fields. Both constructors constrain
the key in Cairo memory. The witness supplies no lookup index.

A search scans the source inventory forwards and the created inventory
backwards. Each nonmatching key costs one field comparison. A matching key
triggers equality checks on the original kind, full 32-byte digest and
32-byte owner. An unsuccessful candidate resumes at the following record,
and absence requires reaching the end of the same inclusive range. First
and last match semantics, reuse of an existing matching node, and payload
comparison on reuse are preserved. Worst-case lookup work remains linear.

## Measured state workloads

The baseline is the partial empty ROM at `1c08d3d`. Both programs used the
same input, VM and public statement. Measurements used an Apple M4 Max,
OxCaml 5.2.0+ox and cairo-compile 0.14.3a3.

| Suite and workload | Baseline steps | Candidate steps | VM time ratio | Cold process ratio |
| --- | ---: | ---: | ---: | ---: |
| BLAKE2s transfer | 381,977 | 368,408 | 1.014× | 0.998× |
| BLAKE3 transfer | 382,187 | 368,395 | 1.021× | 1.006× |
| BLAKE2s declaration state | 206,927 | 203,675 | 1.009× | 1.010× |
| BLAKE3 declaration state | 185,666 | 183,099 | 1.008× | 1.006× |

The BLAKE3 transfer's prefix loop fell from 41,720 to 26,994 instructions.
Full tail comparisons still took 24,194. The compiled program grew by three
words (12,053 to 12,056). [15 alternating-order measurements](paired.json)
record the medians of paired baseline/candidate ratios. The timing changes
were small on these fixtures.

An additional four-record unrolled forward/reverse scan reached 366,881
BLAKE2s and 366,839 BLAKE3 transfer steps. It duplicated the loop, saved
less than 0.5% on each transfer and increased BLAKE3 declaration work by
51 steps compared with the single-loop candidate. The retained implementation
uses the single directional loop.

## Checks

Build two state programs following the parent directory's instructions,
using `--empty-byte-rom partial` on both and `--lookup-key` on the candidate.
All four tested replays emitted the required 110 public bytes and matched
every byte of all 392 exported span records. BLAKE3 and BLAKE2s recomputation
checked each digest. For each suite the baseline and candidate also rejected
five modified inventories in Cairo: a duplicate authentic record, reversed
record order, a missing inventory, a changed owner, and a digest with its
leading byte preserved and its final byte changed.

```sh
python3 bench/pq_span/lookup_checks/compare_witnesses.py "$audit" "$baseline/program.json" "$candidate/program.json" "$input" "$expected"
roots="$candidate:bench/pq_span:$bindings:$perseverance/protocol/cairo/pq-os/cairo:$perseverance/protocol/cairo/starknet-os-program/src/cairo:$perseverance/protocol/cairo/commitments/cairo"
"$cairo_compile" bench/pq_span/lookup_checks/collisions.cairo --proof_mode --cairo_path "$roots" --output "$candidate/collisions.json"
"$cli" --proof_mode --layout small --air_public_input "$candidate/public.json" --air_private_input "$candidate/private.json" --trace_file "$candidate/trace.bin" --memory_file "$candidate/memory.bin" "$candidate/collisions.json"
```

The focused collision program checked empty ranges, complete misses, a
matching digest under another kind or owner, distinct digests with equal
leading bytes, and multiple exact hits in opposite search directions.
It completed under the standard small Cairo proof layout with a 4,096-step
padded trace and emitted AIR inputs. The lookup uses ordinary Cairo memory
and field equalities throughout. No STARK proof was generated; the full
state program still uses the separate experimental byte-span hash ABI.

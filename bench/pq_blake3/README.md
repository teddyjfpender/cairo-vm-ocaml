# Perseverance BLAKE3 compression

The experimental execution layout `perseverance_blake3` accepts a CairoZero program declaring `blake3`. Each 44-cell instance contains eight chaining words, sixteen message words, two little-endian counter limbs, the block length and flags, then sixteen deduced output words. Each word fits u32, block length is at most 64 and flag bits 7 and above are reserved. The first eight output words form the next chaining value. The VM computes all sixteen, checks preassigned output cells at secure finalization and rejects incomplete input instances. Ordinary layouts, insecure execution, proof mode and standard Cairo PIE encoding reject programs using the experimental builtin.

## Compare the Cairo programs

Compile the software program against the generated bindings of the matching Perseverance pq-snos build. The two programs chain 256 compressions through distinct CVs. They emit the same eight-word final CV.

```sh
roots="$PQ_BINDINGS:$PERSEVERANCE/protocol/cairo/pq-os/cairo:$PERSEVERANCE/protocol/cairo/starknet-os-program/src/cairo:$PERSEVERANCE/protocol/cairo/commitments/cairo"
cairo-compile bench/pq_blake3/software.cairo --cairo_path "$roots" --no_debug_info --output /tmp/b3-software.json
cairo-compile bench/pq_blake3/builtin.cairo --no_debug_info --output /tmp/b3-builtin.json
dune build --profile release bin/main.exe bench/pq_blake3/warm.exe
python3 bench/pq_blake3/compare.py _build/default/bin/main.exe /tmp/b3-software.json /tmp/b3-builtin.json
_build/default/bench/pq_blake3/warm.exe /tmp/b3-software.json /tmp/b3-builtin.json
```

On an Apple M4 Max and OxCaml 5.2.0+ox the straight-line Cairo compression used 360,757 instructions, and the builtin program used 15,922 (22.66× fewer). With programs loaded once, each trial still creates a fresh VM instance, runs it and performs secure finalization. Across 31 alternating trials the medians were 5.067 ms and 0.433 ms (11.70×). In nine fresh CLI processes per side the medians were 12.91 ms and 8.14 ms (1.59×). These cases exercise serial compression without tree traversal, an authenticated trie or proving. The [deduction benchmark](../pq_deduction/README.md) isolates cell marshalling and caching within the builtin.

## Audit the state workload

The [audit runner](../pq_state/audit.ml) accepts a caller-selected compiled program, a bounded PSTC input and a separately supplied expected public output. It counts Cairo instructions and checks every experimental compression output against portable OCaml. The optional last two arguments record per-PC instruction counts and ordered 44-word instances (u32 little-endian).

```sh
dune exec --profile release bench/pq_state/audit.exe -- "$PQ_PROGRAM" "$PSTC_INPUT" "$EXPECTED" 50000000
dune runtest --profile release
```

The native experiment reproduces the full 110-byte public state statement. The matched transfer consumed 255 compressions and 620,274 steps. The large declaration state audit consumed 14,094 compressions and 9,399,487 steps. Production Stwo receipts use the separate software Cairo program. Qualifying the native layout for proof acceptance requires binding its memory relation to a verifier.

Across eleven alternating pairs on the same machine, the transfer median for secure execution including finalization went from 11.682 ms in software to 5.685 ms with the builtin (2.05×). The large declaration state median went from 407.954 ms to 89.766 ms (4.54×). Fresh-process medians including JSON loading, output checking and, for the builtin, portable verification of every compression were 24.97→15.50 ms and 440.32→115.78 ms respectively. These local timings exclude proving.

### Compare just the source-class identity

With the same Cairo compiler environment, generate and compile the ordinary Starknet fixture. Its data section holds the parsed Sierra words. The generator independently prints the expected class hash, supplies the ABI hash as the ordinary OS does and omits the cost of parsing JSON. The VM renders large output felts as signed decimals; compare them modulo the Cairo prime.

```sh
source_class="$PERSEVERANCE/tests/execution/fixtures/pvid-map/artifacts/map.sierra.json"
python bench/pq_state/standard_source.py "$source_class" /tmp/ordinary-class.cairo
cairo-compile /tmp/ordinary-class.cairo --cairo_path "$PERSEVERANCE/protocol/cairo/starknet-os-program/src/cairo" --output /tmp/ordinary-class.json
_build/default/bin/main.exe /tmp/ordinary-class.json --layout starknet --secure_run true --stats --print_output
```

For PVID, compile [source_identity.cairo](../pq_state/source_identity.cairo) with the bindings above, and pass the framed source plus its independently generated expected digest to the audit runner. Generate those files in an environment containing the wallet SDK dependencies:

```python
from pathlib import Path
import sdk
source = Path("map.sierra.json").read_bytes()
for suite in ("blake2s", "blake3"):
    Path(suite + ".input").write_bytes(sdk.frame(suite, 1, sdk.blob(source)))
    Path(suite + ".output").write_bytes(sdk.class_id(suite, source))
```

The source-class-only comparison took 21,672 steps and 1,951 Poseidon instances on ordinary Starknet, 2,255,664 Cairo steps on software BLAKE2s, and 6,617,668 on software BLAKE3. These cases cover different identities defined on the exact same file. Starknet hashes 3,885 parsed Sierra felts plus component values. PVID hashes 185,479 bytes including framing.

The [PC report](../pq_state/pc_costs.py) maps the runner’s optional PC counts to the enclosing compiled function. It reports exclusive instruction counts. On the 9,399,487-step declaration state audit, `pack_groups` used 2,536,053 instructions, `four` used 2,351,998, and `checked_groups` used 2,117,164. Together those byte checks and packing loops occupied 74.5% of the remaining instructions.

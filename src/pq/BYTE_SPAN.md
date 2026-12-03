# Experimental byte-span hash ABI

The execution layouts `perseverance_blake2s_bytes` and
`perseverance_blake3_bytes` each accept the matching `blake2s_bytes` or
`blake3_bytes` builtin. Each record occupies exactly 36 Cairo memory cells.

| Offset | Value |
| --- | --- |
| 0, 1 | Pointer to the first span and its byte count |
| 2, 3 | Pointer to the second span and its byte count |
| 4 through 35 | The 32 digest bytes in standard digest order, one unsigned byte per felt |

The digest covers the first span followed immediately by the second.
Lengths are unsigned felts. Both pointers must identify allocated, ordinary
real segments, including at zero length. An empty span may start at its
segment's used end. Nonempty spans must fit the assigned extent and every
referenced cell must already contain a felt in 0 through 255. Spans can
overlap. The source segments use ordinary Cairo write-once semantics.
Builtin segments cannot supply input bytes, eliminating recursive deduction.
Temporary source pointers and relocations into descriptor segments are rejected.

The maximum combined input is 16 MiB per record. A VM accepts at most 65,536
records and charges at most 256 MiB over its lifetime. The first computation
charges the larger of 64 bytes and the combined input length before extracting
bytes or calling the provider. All 32 outputs are cached per instance and
subsequent output reads reuse them. A byte-validation failure after reservation
consumes that charge. Secure finalization forces every used descriptor and
checks each supplied output against the computed digest, including records
whose outputs were never read by the program.

When a descriptor is read, validation first checks its instance index. An
unassigned pointer or length defers deduction until all four cells exist.
For a complete descriptor, the VM validates the first span and then the
second, checking pointer kind, segment ownership, length and extent in that
order. It checks the combined length and remaining work budget before
scanning either span. A non-byte or hole fails at the first offending
source address, scanning the first span before the second. At finalization,
an incomplete descriptor is an error.

These bounds are local execution policy. The byte count is independent of the
Cairo instruction counter. The profile has no AIR or PIE encoding.

Run `dune runtest test/pq_byte_span test/pq_byte_hash` for VM boundary and
independent digest tests.

## Check an authenticated state witness

The separate executables `oxcairo-pq-state-blake2s` and `oxcairo-pq-state-blake3` accept only their respective checked state layout. Each takes a local compiled program, its independently provisioned SHA-256 pin, a binary state witness, a binary expected statement, and a positive step limit. The 110-byte statement contains the descriptor, parent root, ordered-write digest and post-state root. A trusted certificate verifier can supply it from a validated decision package. The operator separately selects and pins the experimental program. This is a secure VM execution check. The fast program is outside the node's genesis-pinned standard Cairo proof identity.

```sh
cairo-vm-ocaml "$compiled_state" --pack_program state.packed
oxcairo-pq-state-blake3 state.packed "$trusted_program_sha256" state.input state.output 50000000
```

The checker hashes and parses the same immutable program snapshot, loads the witness into fresh Cairo memory, enforces the step and builtin work limits and matches every public output byte after secure finalization. Packed programs contain their executable hints and metadata. Obtain the pin through trusted configuration when distributing a packed artifact. The existing Starknet runner keeps its own command and layout. The [installed checker gate](../../bench/pq_span/byte_input/check_cli.py) checks real outputs for both suites and rejection of changed program, wrong suite, changed statement and exhausted budget.

For the separate two-forest state program, pass `--forest` before the five existing arguments. This selects the layout containing output, range-check and the fixed-suite byte builtin, and bounds the private tape at 65,536 bytes. Provide the trusted SHA-256 of the compiled forest program and the independently certified 110-byte state statement. The JSON report identifies the witness format. The installed checker accepts the disclosed storage and metadata operations implemented by the pinned program. The optional `check_cli.py --forest OVERLAYS` gate runs both real transfer and storage-deletion tapes, and checks the mismatched ABI, opposite suite, resource limit and oversized witness.

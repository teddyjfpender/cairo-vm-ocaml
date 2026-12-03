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

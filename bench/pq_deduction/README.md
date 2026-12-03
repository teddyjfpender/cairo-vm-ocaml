# BLAKE3 VM deduction microbenchmark

Run `dune exec bench/pq_deduction/pq_deduction.exe` on each implementation.
The executable measures 8,192 distinct 44-cell instances per sample. It reads
all 16 outputs, exercising one cold computation and 15 warm cache hits per
instance. The prepared-memory workload starts its timer after writing the
28 input cells. The complete workload also times the 28 VM input writes
and 16 VM output writes. Both include growth of the deduction cache.

On an Apple M4 Max with OxCaml 5.2.0+ox, Dune 3.25.0 and the default Dune
profile, the median results per instance were:

| Workload | Initial builtin | Direct segment | Initial allocated bytes | Direct allocated bytes |
| --- | ---: | ---: | ---: | ---: |
| Prepared inputs, 16 deductions | 758 ns | 380 ns | 2,032 | 1,024 |
| VM writes, 16 deductions, output writes | 1,008 ns | 631 ns | 2,032 | 1,024 |

[samples.txt](samples.txt) records the process index, implementation, workload,
ns/instance, bytes/instance and output checksum. Six processes ran sequentially
in baseline/candidate/candidate/baseline/baseline/candidate order. The first
sample of each workload per process was warmup, leaving 18 per implementation
and workload. All checksums were `2c33d338c`.

The base checkout was `afc9719298d0d6e68743b5ab079eed602a3d1e9c` with the
experimental builtin added locally. The two deducer source snapshots had
SHA-256 `4c5a3bcd0c30e25da6d8ac6e939bbe00f193555d5cb95e595f540bdb65ddcc01`
(initial) and `c697bd32e4d7f2bcd0a330362fca0eaa521894e760b104b6d9e1bb32bc139e26`
(direct). The corresponding native compression sources had SHA-256
`f821c5e8afdf237f16df5135bebfe70500a4e5bb59e263e6b5eb7909679d0bd9` and
`b302683c2a8996751e8dccfa2a1a9658acd2b7e8a2a2c62b6583514e61ec91d3`.
The benchmark measures host VM processing per compression. Cairo instruction
counts, transaction execution, witness construction and proving are separate measurements.

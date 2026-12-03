# Repeated compact declaration verification

The opt-in local verifier session loads and checks its independently trusted compact program once. It accepts a finite sequence of declaration decisions over stdin and returns the same per-decision receipt as the one-shot verifier. An immutable decoded program image is shared. The VM, hint input binding, memory, CPU step allowance and checked-byte work budget are new for every decision. Temporary field-value storage is scoped to each invocation, including exceptional exits.

| Fixed suite | Eight one-shot processes | One eight-decision session | Median paired wall speedup | Startup to ready | Post-ready valid decision | Session total / 8 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| BLAKE2s | 69.58 ms | 30.25 ms | 2.32× | 5.98 ms | 3.44 ms | 3.78 ms |
| BLAKE3 | 64.68 ms | 25.14 ms | 2.56× | 6.03 ms | 2.73 ms | 3.14 ms |

Measurements on an Apple M4 Max use 21 paired trials per suite. Each trial checks five copies of a real signed declaration and three failures. Failures cover a changed transaction-list pin, damaged forest and conflicting join pin. Median valid one-shot calls took 9.58 ms and 8.86 ms respectively. Each session request reads the same fixture files used by one-shot and pipes the complete expected statement and approximately 424 KB of compact tape. Totals span process launch, ready, requests and responses, public receipt checks, EOF, completion and process exit. Repeated fixtures reuse host file caches; every accepted decision executes the program in fresh VM memory. [Raw paired observations](paired.json)

## Local protocol PSDV/1

Start one suite-specific child, for example:

```sh
oxcairo-pq-state-blake2s --signed-declaration-session compact.packed "$trusted_program_sha256" 50000 8
```

The session accepts an exact count of 1–64 requests and a positive per-request step limit of at most 50,000,000. A 300-second absolute lifetime also bounds waiting for input or output. It does not open a socket or discover a peer. The caller provisions the trusted program and sources each independent expected public statement.

Every response is a four-byte big-endian unsigned length followed by exactly that many UTF-8 JSON bytes. Clients should cap response size at 2,048 bytes. The first response has `status=ready`, `protocol=PSDV/1`, the fixed layout and program pin, the per-request step cap, and the request count. Validate these against the expected session configuration.

Each request starts with a four-byte big-endian body length, then a four-byte big-endian ordinal starting at one, 346 expected public bytes, and the compact tape. The body length is 350 plus the exact tape length, capped at 350 + 461 + 1 MiB. Send requests serially and check each reply's ordinal. A `verified` reply includes a nested one-shot receipt. A `rejected` reply has no receipt and permits the next ordinal. Fatal VM, framing and I/O errors end the process. After receiving the reply for the advertised count, close stdin. Require a `complete` reply giving the count and number rejected, followed by EOF and successful process exit. Invalid framing, early EOF or trailing bytes prevent successful completion. [Example client](frames.py)

## Reproduction

```sh
dune build --profile release @runtest bin/pq/check_blake2s.exe bin/pq/check_blake3.exe
python3 bench/pq_declaration_session/compare.py \
  _build/default/bin/pq/check_blake2s.exe _build/default/bin/pq/check_blake3.exe \
  test/pq_signed_declaration_cli /tmp/session-paired.json
```

Process tests cover both suites, mixed valid and invalid requests, repeatable receipts after exceptions, replacement of the on-disk program after startup, 64 consecutive successful requests, budget exhaustion, a partially assigned unread SHA3 descriptor, cross-frame ordinal errors, malformed lengths, early EOF, trailing bytes and setup limits. [Process tests](../../test/pq_signed_declaration_cli/check_session.py)

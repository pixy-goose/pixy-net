# PIXY-004 · Native TCP on Windows x64

- [x] Verify and merge documentation PR #1, sync main and branch from 2d2f61e.
- [x] Exercise direct and adapted Winsock calls, measure overhead and choose a backend.
- [x] Implement lifecycle, numeric endpoints, listeners, connections and bounded transfers.
- [x] Exercise IPv4, IPv6, timeout, refusal, stale handles and repeated cleanup.
- [x] Run echo examples, failure cases, partial transfers and repeated cleanup tests.
- [x] Compare latency and throughput with native C and record the methodology.
- [x] Verify the Windows workflow, document the [API](API.md) and update [project status](PROJECT.md).
- [x] Push tested commits and open [PR #2](https://github.com/pixy-goose/pixy-net/pull/2) for independent review.

## Review checkpoint

Both local build configurations passed. GitHub's first Windows checkout
converted Goose sources to CRLF. Pinning LF in `.gitattributes` resolved
the format failure. The test commands are in the [README](../README.md).
The [benchmark report](BENCHMARKS.md) includes the observed variance.

### Guarded partial EOF

The [loopback smoke test](../tests/smoke.goose) requests eight bytes
between two guard bytes. After the client sends `hello` and shuts down
writes, `receive_exact` reports five bytes and `tcp::EOF`. The test checks
the payload, both guards and all three unused bytes against their expected
values. The client still receives the reply `ok`.

On Windows x64 with Goose v2026.6, the debug and optimized suites each
passed 100 cycles on 127.0.0.1 and 100 on ::1. Neither run skipped IPv6.

## PIXY-004-R · Revision of 98fdfbb

- [x] R01 Replace the coarse clock and reject expired attempts. A 10 ms
  two-byte read previously timed out at 3.18 ms with one byte or succeeded
  at 14.28 ms. The probe started near a tick boundary with sends at
  roughly 3 and 14 ms. The controlled clock covers expiry, early wait return,
  late readiness, sub-millisecond remainder and successful retry.
- [x] R02 Check every benchmark reply. All six early corruption cases
  previously produced timings and exit code zero. Now all six fail explicitly.
- [x] R03 Match native C socket configuration, absolute deadlines and
  partial retries to PIXY. [Six trials](BENCHMARKS.md) include the same
  per-round tagging and verification in all clients.
- [x] R04 Force a timeout after five sent and three received bytes, verify
  unchanged deadlines and resume both suffixes. Drain and compare all
  16,777,217 bytes after real backpressure, regardless of OS buffer size.
- [x] R05 Check reset separately from EOF. With a 4 KiB receive buffer,
  half-close before reading, delay 200 ms, then require an exact echo,
  EOF and clean server exit at four sizes from 8,193 to 524,288 bytes.
  No loss observed. See [delivery limits](API.md#transfers-and-errors).
- [x] R06 Report cleanup errors. Injected error 10055 was lost on startup,
  open and accept failure paths. The native fault tests now recover both
  errors. The Goose test verifies stop closes a retained handle by rebinding
  the same port and exercises a retained startup reference.
- [x] R07 Check SDK layouts at compile time and exercise the Goose slice
  and out-parameter ABI in both build modes.

### Revision verification

With the [README prerequisites](../README.md), run in PowerShell from the
repository root.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Stress
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Optimized -Stress
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark.ps1
```

Both stress runs passed locally on Windows x64 with Goose v2026.6 and
MSVC 19.52.37029. Each ran six passes including the initial suite.
Together they covered 2,400 IPv4/IPv6 connection cycles and 48 delayed
readers. Process handles measured 70 after cycles 5 and 100 in each
address-family run. The [benchmark report](BENCHMARKS.md) records
the corrected comparison and its limitations.

Independent re-review required before merge. No release.

### Abortive close and recovery

The [error tests](../tests/errors.goose) use zero-time linger to force
an abortive client close. The peer must receive zero bytes and
`WSAECONNRESET` (10054). Closing the peer leaves only the listener live.
The test reconnects to that listener, verifies that both old connection
tokens stay invalid, transfers a byte and stops the runtime with no live
sockets.

On Windows x64 with Goose v2026.6, both debug and optimized suites
observed 10054 and passed recovery on 127.0.0.1 and ::1. Neither run
skipped IPv6. Only an IPv6 listen failure with 10047 or 10049 permits
a skip.

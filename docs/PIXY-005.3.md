# PIXY-005.3 · Native Windows UDP

Based on `674aa26`. The numbering continues the Goose ownership probe
(PIXY-005.1) and [shared foundation](PIXY-005.2.md). No UDP number was
assigned in the checked-in roadmap or GitHub milestones. This identifier
is provisional pending review.

## Scope

- [x] Specialize shared slot management for distinct TCP and UDP owners.
- [x] Bind numeric IPv4 and IPv6, send one datagram and identify its sender.
- [x] Support immediate attempts, bounded waits and explicit truncation.
- [x] Exercise native faults, ownership, rollback, interoperation and stress.
- [x] Compare against direct Winsock and rerun TCP regressions.
- [x] Review `2dfbdae` independently and address all four findings.
- [ ] Obtain explicit approval to merge [PR #7](https://github.com/pixy-goose/pixy-net/pull/7).

See the [API](API.md#udp-datagrams), [architecture](ARCHITECTURE.md#windows-udp)
and [decision record](DECISIONS.md#d007-windows-udp).

## Independent review and resolutions

The engineering review of `2dfbdae` recommended approval with one Medium
and three Low findings. No Critical or High findings were reported.

1. **Medium — short Windows waits.** The [new timeout benchmark](BENCHMARKS.md#windows-timeout-distribution)
   reproduces the coarse return latency in direct Winsock. The API now
   explains what a deadline guarantees. Keep absolute deadlines and
   blocking readiness waits without changing system timer resolution.
2. **Low — native parsing errors.** The [shared parser](../native/windows_common.c)
   distinguishes malformed input from [InetPtonA failures](https://learn.microsoft.com/en-us/windows/win32/api/ws2tcpip/nf-ws2tcpip-inet_pton).
   An injected IPv4 error 10047 and IPv6 error 10014 now survive TCP open,
   UDP bind and endpoint conversion. Malformed text still returns −1 with
   a stale last error. Subsequent valid parses succeed.
3. **Low — retained rollback sockets.** The [owner](../native/owner.goose)
   marks retained slots cleanup-only without enlarging them. The
   [TCP](../tests/errors.goose) and [UDP](../tests/udp_lifetime.goose)
   tests reconstructed exact tokens and reproduced the defect before
   the fix. They now require rejection on every public socket operation.
   An injected close error 10038 leaves the retained slot inaccessible
   while stop closes its sibling. Retry frees the port, clears the cleanup
   error and permits safe reuse.
4. **Low — scoped IPv6 replies.** The [native mock](../tests/native_checks.c)
   now inspects family, all 16 address bytes, scope, port, address length,
   payload length and binary contents on both the initial send and retry.
   Seven isolated mutations of the adapter each failed the new check.
   A real scoped network remains untested.

### Revision verification

The commands below passed locally on Windows x64 with the sources at
`0c1ccc4`. Both six-pass stress runs exercised IPv4 and IPv6 without
skips. All 48 handle sample pairs matched across 2,400 TCP and 2,400
UDP cycles. All 18 TCP and 120 UDP benchmark rows completed. The six
TCP and twelve UDP fault cases failed as intended. Independent
recalculation verified all 24 timeout statistics from 1,200 observations.

Additional local review probes confirmed that reconstructed UDP tokens
now return `CLOSED`, the injected native parser code survives both
address families, and the scoped destination reaches the outgoing call.
These separate probes also passed 832 guarded datagram cases, 242 native
guard-page cases, 600 concurrent runtime cycles and 26 damaged or
misdirected benchmark reply cases.

## Verification

From the repository root with the [Windows prerequisites](../README.md),
run the following PowerShell commands.

```powershell
goose --version
goose toolchain
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Stress
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Optimized -Stress
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark.ps1 -Trials 6
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-udp.ps1 -Trials 6
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-timeouts.ps1 -Samples 200
```

### Original implementation

Verified locally on 2026-12-22 with the sources at `1827e31`, Windows
x64 build 26300, Goose v2026.6 (runtime `7dae532b125a`) and MSVC
19.52.37029. Both stress runs passed, each with six passes of the
repeated cases. No IPv6 skip occurred.

- **Goose and FFI.** The bundled v2026.6 [reference](https://github.com/aardappel/goose/blob/v2026.6/docs/reference.md)
  describes generic specialization and C calls in sections 18 and 24.
  Offline checks and MSVC builds exercised two distinct root types and
  typed tokens with the [same helpers](../native/owner.goose).
  [Native checks](../tests/native.goose) exercised guarded subslices and
  scalar outputs. The [datagram tests](../tests/udp.goose) passed const
  subslices, mutable interior and zero-length slices, and fixed endpoint
  fields through the actual adapter. They checked guards, binary data,
  source addresses, ports, saved replies and queued message boundaries.
- **Failures and timing.** The [controlled adapter](../tests/native_checks.c)
  tested immediate would-block, expired attempts, 777 µs remaining after
  an early wake, readiness at expiry, maximum signed millisecond budget,
  retry success, failed select, a short send, lengths over `INT_MAX`,
  a scoped IPv6 source and failed configuration with failed rollback.
  The [live tests](../tests/udp_lifetime.goose) also required a 25 ms
  timeout within a 1 µs early tolerance and successful reuse afterwards.
- **Size and lifetime.** Both families delivered 60,000 bytes and their
  respective 65,507 and 65,527-byte payloads. One byte over each ceiling
  returned 10040 and left the queue empty. Two UDP runtimes rejected
  foreign handles, one survived the other's stop and a TCP listener
  remained usable after UDP stop. Across 2,400 UDP bind/exchange/close
  cycles the process handle samples at cycles 5 and 100 matched in every
  run (71 IPv4, 72 IPv6). A simulated failed rollback with a real socket
  released its port at stop.
- **Interoperation.** In each build, two [Python peers](../tests/peers.py)
  per family alternated sending to the [Goose server](../examples/udp_echo.goose)
  after a delay. Empty, binary and large messages returned to the right
  source with exact contents.
- **TCP.** The same runs covered 2,400 connection cycles, 12 transfers
  of 16,777,217 bytes, 48 delayed readers, two echo pairs, reset, EOF,
  error and cleanup cases. All 18 TCP benchmark rows completed. The six
  TCP corruption probes failed as intended.
- **UDP measurements.** All 120 rows completed and both clients rejected
  every [negative control](BENCHMARKS.md#udp-loopback-comparison).

The evidence covers Windows x64 loopback. Physical links, packet loss,
congestion, scoped interfaces and other operating systems remain untested.
A successful local send gives no delivery guarantee.

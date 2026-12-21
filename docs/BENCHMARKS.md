# PIXY-004 measurements

## TCP loopback comparison

Run from the repository root on Windows with the [build prerequisites](../README.md).

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark.ps1
```

This revision supersedes the measurements at `98fdfbb`. Those clients
checked only the last reply of a batch and the C client used blocking I/O.
The script first runs a [faulty peer](../tests/peers.py) that flips the
last byte of the first measured reply at each size. It requires exit code
1 and the corruption diagnostic from every client in all six cases.

Measured 2026-12-21 on an AMD Ryzen 7 7435HS, Windows x64 build 26300,
Goose v2026.6, MSVC 19.52.37029, `-O2`. Six trials rotated the three
clients against fresh instances of the same [PIXY echo server](../examples/echo_server.goose).
Each trial used IPv4 loopback, one persistent connection, TCP_NODELAY,
reused buffers and one outstanding request. Each request carries a
two-byte iteration number and the low byte of the batch count. These
distinguish iterations and phases at each size. Clients compare the entire
echo on **every** round, warmup included. Tagging and validation are inside
the timers. Startup, connection setup and teardown are outside.

| Client | 32 B mean RTT, µs | 64 KiB echo payload, MiB/s |
| --- | ---: | ---: |
| [PIXY](../bench/client.goose) | 75.57 (62.32–112.59) | 299.72 (163.77–470.64) |
| [Matched native C](../bench/baseline.c) | 71.95 (60.58–106.20) | 267.63 (194.16–495.69) |
| [Direct Goose DLL calls](../bench/direct.goose), blocking | 79.97 (56.00–110.43) | 325.83 (243.55–561.73) |

Values are medians of six trial results with min–max in parentheses.
The script writes `build/loopback.csv`. See [recorded elapsed times](../bench/results/windows-x64.csv).

- Warm up with 256 small exchanges. Divide elapsed nanoseconds for 5,000
  measured exchanges by 5,000,000 to get mean round-trip microseconds.
- Warm up with 16 large exchanges. Divide 32 MiB by elapsed seconds for
  512 measured exchanges. Count request bytes once, excluding reply bytes.

PIXY and the matched C loop compile the same [TCP adapter](../native/windows_tcp.c)
and [shared Windows code](../native/windows_common.c).
Both use nonblocking sockets, `select` on would-block, a five-second deadline
per full send and another per exact receive. Both retry suffixes after
short transfers. The [C harness](../bench/baseline.goose) handles arguments
and printing in Goose. C times its own loops with QPC. PIXY uses
`clock_ns()`, validates handles and crosses the ABI for native calls.
This compares client loops over a shared transport. It cannot independently
validate the adapter or isolate FFI cost.

The direct DLL experiment uses blocking I/O with per-call socket timeouts.
It is outside the matched comparison. The ranges overlap and vary widely.
These serial loopback trials establish neither a speed advantage nor
a sustained bandwidth or tail-latency guarantee.

## Direct bindings and C adapter

Windows x64, Goose v2026.6, MSVC 19.52.37029, default optimized build.
From the repository root with a `build` directory, run
`goose build bench/ffi.goose --offline -o build/ffi.exe` then
`.\build\ffi.exe`. The program alternates order across six pairs. Discard
the first pair. Divide each elapsed time by its call count and take the
median of the five remaining observations.

| Path | 2,000,000 htons calls, ns/call | 2,000 socket + close cycles, µs/cycle |
| --- | ---: | ---: |
| Goose DLL binding | 2.70 | 31.32 |
| Goose to C adapter | 3.00 | 28.82 |

These are the original backend-selection measurements. Alongside the
revised TCP trials the direct and adapted medians were 2.42 and 2.72 ns
per swap and 26.87 and 26.99 µs per cycle. Both checksums were 65530808320.
The swap measurement includes loop, conversion
and function cost. It does not isolate a pure FFI penalty. Cycle times
varied across runs and included OS costs. This probe transfers no data.

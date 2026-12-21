# PIXY-004 measurements

## TCP loopback comparison

Run from the repository root on Windows with the [build prerequisites](../README.md).

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark.ps1
```

Measured 2026-12-21 on an AMD Ryzen 7 7435HS, Windows x64 build 26300,
Goose v2026.6, MSVC 19.52.37029, `-O2`. Six trials rotated the three
clients against fresh instances of the same [PIXY echo server](../examples/echo_server.goose).
Each trial used IPv4 loopback, one persistent connection, TCP_NODELAY,
reused buffers and one outstanding request. Connection setup, process
startup and final buffer comparisons are outside the timers.

| Client | 32 B mean RTT, µs | 64 KiB echo payload, MiB/s |
| --- | ---: | ---: |
| [PIXY](../bench/client.goose) | 87.94 (81.74–91.03) | 192.01 (114.71–362.42) |
| [Direct Goose DLL calls](../bench/direct.goose) | 85.65 (83.05–89.67) | 110.39 (67.41–426.79) |
| [Native C](../bench/baseline.c) | 83.87 (81.42–91.63) | 68.90 (39.11–105.90) |

Values are medians of six trial results with min–max in parentheses.
The script writes `build/loopback.csv`. See [recorded elapsed times](../bench/results/windows-x64.csv).

- Warm up with 256 small exchanges. Divide elapsed nanoseconds for 5,000
  measured exchanges by 5,000,000 to get mean round-trip microseconds.
- Warm up with 16 large exchanges. Divide 32 MiB by elapsed seconds for
  512 measured exchanges. Count request bytes once, excluding reply bytes.

The [C harness](../bench/baseline.goose) passes a port into C and prints
the results. The native loop and both timers run entirely in C. Direct
Goose and C use blocking Winsock with per-call timeouts. PIXY checks
handles and uses nonblocking calls with an overall transfer deadline.
These differences and the shared server prevent attributing timing
differences solely to FFI. Throughput varied substantially. This measures
a serial echo workload and provides no sustained bandwidth or tail-latency
guarantee.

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

These are the original backend-selection measurements. A second run
alongside the TCP trials measured 2.30 and 3.48 ns per swap, and 30.64
and 30.24 µs per cycle, respectively. Both checksums were 65530808320.
The swap measurement includes loop, conversion
and function cost. It does not isolate a pure FFI penalty. Cycle times
varied across runs and included OS costs. This probe transfers no data.

# PIXY Net measurements

## Windows timeout distribution

Measure how long idle calls take to return on the [Windows setup](../README.md).

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-timeouts.ps1 -Samples 200
```

The [Goose benchmark](../bench/timeouts.goose) compares public UDP
`receive_from` with [direct Winsock waits](../bench/timeouts.c) on the
same nonblocking IPv4 loopback socket. PIXY includes the initial receive
attempt, deadline checks and any retries. Each native control makes one
readiness call, isolating the wait. All three paths use the same QPC
microsecond clock. Unexpected data, readiness or API errors fail the run.
PIXY must return `TIMEOUT` with zero bytes and an unchanged buffer at
or after its deadline.

The program discards three warmup rounds per budget and rotates the
starting method every round. Each CSV row contains one observation per
method. The [script](../scripts/benchmark-timeouts.ps1) saves
`build/timeouts.csv` and `build/timeout-summary.csv`. It sorts each series
numerically and takes the nearest rank (one-based index
`ceil(p × N / 100)`). CI runs a short functional check without a latency
ceiling. Use the full run for percentile comparisons.

### Observations

Measured on 2026-12-22 at `0c1ccc4`, Windows x64 build 26300,
AMD Ryzen 7 7435HS, Goose v2026.6 and MSVC 19.52.37029 with `-O2`.
All figures are elapsed microseconds, including the requested wait.
The [raw measurements](../bench/results/timeouts-windows-x64.csv)
contain 200 samples per budget and method.

| Budget | Method | p50 µs | p95 µs | p99 µs | Max µs |
| --- | --- | ---: | ---: | ---: | ---: |
| 1 ms | PIXY | 15714 | 16466 | 16966 | 17392 |
| 1 ms | select | 15713 | 16552 | 16862 | 17010 |
| 1 ms | WSAPoll | 15628 | 16573 | 16987 | 17309 |
| 5 ms | PIXY | 15665 | 16606 | 17135 | 17493 |
| 5 ms | select | 15604 | 16501 | 16697 | 16892 |
| 5 ms | WSAPoll | 15710 | 16539 | 16888 | 17080 |

The independent review of `2dfbdae` measured 1 ms medians of 15.658 ms
for PIXY and 15.552 ms for native select over 50 trials. The new data
show the same coarse wakeup behavior. No early return occurred in
1,200 observations. The observed maximum depends on host scheduling
and timer behavior and gives no upper bound for other runs.

### Readiness alternatives

[WSAPoll](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsapoll)
showed no consistent improvement over
[select](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-select).
A separate local C experiment reused an FD_READ event and a
[high-resolution waitable timer](https://learn.microsoft.com/en-us/windows/win32/api/synchapi/nf-synchapi-createwaitabletimerexw).
It blocked on both handles with `WaitForMultipleObjects`, rechecking the
absolute deadline after a timer wake. Over 200 idle waits per budget its
medians were 1.563 ms and 5.314 ms. Two queued datagrams also signaled
the event. This experiment excluded the Goose API, timer creation and
event registration. It did not test write readiness, TCP or failure races.

The experiment changes [socket notification state](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsaeventselect)
and requires additional handle ownership, event reset and cleanup.
The production adapter retains its single-socket waits. It neither spins
nor changes the system timer resolution. See [deadline semantics](API.md#udp-datagrams).

## UDP loopback comparison

Run the [UDP benchmark](../scripts/benchmark-udp.ps1) in PowerShell with
the [Windows prerequisites](../README.md).

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-udp.ps1 -Trials 6
```

Measured 2026-12-22 on an AMD Ryzen 7 7435HS, Windows x64 build 26300,
Goose v2026.6 and MSVC 19.52.37029 with `-O2`. The [runner](../bench/udp.py)
alternated [PIXY](../bench/udp_bench.goose) and [C](../bench/udp_bench.c)
order across six trials. Every client run used its own bound loopback
socket and a fresh process running the same [Goose echo server](../examples/udp_echo.goose).
One request was outstanding at a time. Both clients used exclusive binds,
nonblocking Winsock, the same QPC clock and readiness helper, and separate
five-second budgets for send and receive. The C loop calls Winsock directly
with a prebuilt socket address. The PIXY loop uses the public UDP API and a
preparsed endpoint. Buffers are reused in both.

Each size had 128 warmup and 2,000 measured exchanges per trial. Both
clients tagged every packet with the iteration and phase, compared the
entire echo and checked the sender IP, scope and port. Timers included
these checks and excluded setup, warmup and teardown. Before timing,
both clients rejected a flipped last byte on the first measured echo at
every size and a valid payload from a wrong port at 1,200 bytes. The 12
negative controls ran on IPv4 and required the corruption diagnostic.

Values are medians of six trials. The RTT columns show mean round-trip
microseconds per trial with the trial range in parentheses. Rates count
both directions. For elapsed time in seconds, divide 4,000 datagrams by
elapsed time and multiply the rate by payload bytes divided by 1,048,576
to get MiB/s. The [recorded CSV](../bench/results/udp-windows-x64.csv)
contains all 120 elapsed times and derived rates. The script writes
`build/udp.csv`.

| IP | Bytes | PIXY µs | C µs | PIXY datagrams/s | C datagrams/s | PIXY MiB/s | C MiB/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 | 32 | 28.78 (28.41–29.18) | 28.85 (28.23–29.02) | 69487 | 69319 | 2.12 | 2.12 |
| 4 | 256 | 29.54 (28.87–30.47) | 28.93 (28.60–30.14) | 67720 | 69126 | 16.53 | 16.88 |
| 4 | 1200 | 29.56 (29.05–30.11) | 29.43 (28.75–30.73) | 67669 | 67956 | 77.44 | 77.77 |
| 4 | 8192 | 31.98 (30.93–33.98) | 31.63 (31.05–32.58) | 62538 | 63228 | 488.58 | 493.97 |
| 4 | 32768 | 39.12 (38.17–40.96) | 38.52 (37.07–39.73) | 51131 | 51927 | 1597.84 | 1622.71 |
| 6 | 32 | 29.78 (28.74–33.38) | 29.42 (28.35–30.73) | 67158 | 67989 | 2.05 | 2.08 |
| 6 | 256 | 30.16 (29.07–32.97) | 29.17 (28.85–31.13) | 66369 | 68569 | 16.20 | 16.74 |
| 6 | 1200 | 29.88 (29.15–34.21) | 30.08 (28.98–34.91) | 66934 | 66492 | 76.60 | 76.09 |
| 6 | 8192 | 32.49 (31.73–38.10) | 32.45 (31.47–38.77) | 61561 | 61648 | 480.94 | 481.62 |
| 6 | 32768 | 38.79 (38.28–55.87) | 38.30 (37.35–47.11) | 51565 | 52226 | 1611.42 | 1632.07 |

All trial ranges overlap between clients. The rates describe serialized
loopback echo traffic and exclude protocol headers. They do not establish
a speed advantage, link capacity, saturation throughput or tail latency.
The TCP throughput calculation below counts only one direction.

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

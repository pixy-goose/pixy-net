# PIXY Net measurements

## Windows IOCP datagram loops

This [benchmark](../scripts/benchmark-iocp.ps1) compares the [Goose API](IOCP.md),
a [native C event loop](../bench/io_bench.c), the same loop compiled as
C++17 and a [Rust event loop](../bench/io_bench.rs) over the same C driver.
It measures client code plus real overlapped Winsock I/O. It cannot isolate
backend cost or rank independent implementations of Windows networking.

From the root with the [usual prerequisites](../README.md#build-and-test),
run the first command. The second additionally requires x64 Developer
PowerShell and Rust targeting `x86_64-pc-windows-msvc`.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-iocp.ps1 -Trials 8
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-iocp.ps1 -Supplemental -Trials 8
```

The [runner](../bench/io_bench.py) rotates the starting workload and
method each trial. Each fresh process binds a single exclusive IPv4
loopback socket, posts one or eight receives, sends that many datagrams
to itself and drains all their completions before the next window.
Every method uses 1,200-byte slots, 16-event batches, a two-second wait
and the same QPC clock. After 256 warmup datagrams, time 4,096 more.
Timers include tagging, submission, native staging, polling, take and
validation. Setup and shutdown are outside. Validate request identity,
operation kind, status, count, source endpoint, unique window position
and the full payload with phase and window tags. Flipping the last byte
of the first measured receive must fail each case with a corruption
diagnostic before timings are accepted.

[Recorded run](../bench/results/iocp-windows-x64.csv) on Windows x64
build 26300, AMD Ryzen 7 7435HS, Balanced power plan. Goose v2026.6
`-O2`, MSVC 19.52.37029 `/O2` for C and C++ (`/std:c++17 /EHsc`),
rustc 1.96.0 (LLVM 22.1.2, edition 2024, `-C opt-level=3`). The C
baseline runs inside the Goose executable. Both optional programs
link the same separately compiled MSVC driver objects.

Values are median microseconds per datagram with the range of eight
trial means. Divide `ElapsedUs` by `Datagrams` before taking the median.
Each datagram generates one send and one receive completion.

| Bytes | Depth | PIXY | C | C++ | Rust |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 64 | 1 | 18.957 (18.114-21.406) | 19.230 (16.449-24.906) | 19.657 (18.139-24.372) | 19.570 (17.994-23.140) |
| 64 | 8 | 17.740 (16.552-22.519) | 19.380 (17.231-23.740) | 18.366 (16.998-25.559) | 18.832 (16.893-23.577) |
| 1200 | 1 | 21.049 (19.138-27.672) | 19.498 (18.577-29.376) | 19.362 (18.472-28.167) | 21.283 (18.058-27.293) |
| 1200 | 8 | 18.574 (18.054-22.901) | 19.822 (17.987-27.913) | 18.012 (17.599-21.620) | 18.564 (17.020-22.266) |

All 16 corruption checks and 128 measured batches passed. Dequeues
per 4,096 datagrams fell from 4,096 to 512 at depth eight. All language
ranges overlap within each case. Elapsed times varied across runs.
The measurements do not control for other workloads or scheduling. These trials establish neither a language advantage
nor end-to-end service latency or saturated link throughput.

### Compiler inspection

In x64 Developer PowerShell run

```powershell
. ./scripts/common.ps1
Build-PixyProgram bench/io_bench.goose io_bench '-O2 --stats --bce-lines'
Get-ChildItem "$env:GOOSE_HOME/build" -Recurse -Filter '*.obj' |
    Where-Object { $_.BaseName -match '^(io_bench|windows_iocp)' } |
    ForEach-Object { dumpbin.exe /disasm $_.FullName > "build/$($_.BaseName).asm" }
```

The [Goose loop](../bench/io_bench.goose) borrows payload slices once
and checks their lengths and depth before timing. Iterating the event
slice by reference avoids a copy of each 56-byte record. The compiler
reported 19 of 19 index and five of seven slice checks elided across
the benchmark. The two remaining slice checks occur outside the timed
loop. Generated C and the optimized object retained native receive,
send, poll and take calls and output validation. Poll crosses the ABI
once per batch. The driver allocates at startup and packs each outgoing
address directly into its stable request. Send and take copy payloads.
The separate reply path reuses a received payload and is outside this
measurement.

## Windows hostname resolution

Run the [resolver benchmark](../scripts/benchmark-dns.ps1) from the repository
root with the [Windows prerequisites](../README.md).

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-dns.ps1 -Trials 6
```

The six-trial record was measured 2026-12-23 on an AMD Ryzen 7 7435HS, Windows x64 build 26300,
Goose v2026.6 and MSVC 19.52.37029 at `-O2`. The [Goose loop](../bench/dns_bench.goose)
calls the public API. The [native C loop](../bench/dns_bench.c) calls the
Windows APIs directly and packs each answer in one pass. PIXY validates
the entire list before writing. Both consume UTF-8 `localhost`, port 443,
the same family hints and reusable storage for 16 endpoints. Each compares
the count and all endpoint bytes in order with a reference answer on every
iteration. Both reject an incorrect reference port before measurement.
Startup, reference capture and teardown are outside the QPC timers.

The live control times `GetAddrInfoW` and `FreeAddrInfoW` with the host
already in UTF-16 and hints ready. Each method warms up for 100 calls and
runs 1,000 calls per trial, rotating the first method. All DNS tables
round to the nearest hundredth with ties to even. Differences use
unrounded medians. The first table reports medians
of six trial means, with min–max in parentheses, in **µs per lookup**.

| Filter | Results | PIXY | C | Winsock lookup and release |
| --- | ---: | ---: | ---: | ---: |
| Any | 2 | 308.36 (295.37–319.42) | 310.80 (291.96–328.72) | 312.15 (302.30–380.54) |
| IPv4 | 1 | 289.58 (278.84–305.24) | 285.95 (283.98–349.11) | 290.20 (277.06–366.07) |
| IPv6 | 1 | 292.11 (271.97–409.04) | 281.12 (272.13–365.12) | 284.89 (271.70–412.10) |

The live ranges overlap. Independent lookups vary too much to isolate
small costs by subtracting those times. The replay build redirects the
generated C call with `-Dpx_resolve=px_replay`. It compiles the production
adapter with lookup replaced by a counted borrow of the captured Windows
list and release deferred until the end of the series. The C loop uses the
same list and counter. An assertion checks the exact replay count.
Each loop warms up for 20,000 calls and runs 200,000 calls per trial,
alternating order. These times include the resolver call boundary, UTF-8
conversion, endpoint writes, result comparison and loop costs. Under
Goose v2026.6 with MSVC 19.52.37029 at `-O2`, the timed caller inlines the
public wrapper. The active-runtime and wide-port checks are elided in
this workload with a started runtime and literal port 443. The replay
adapter still checks hostname length, embedded NULs, port, filter and
destination capacity, converts UTF-8 with `MB_ERR_INVALID_CHARS` and
validates native records before writing. The caller still checks status,
count and endpoint contents on each iteration. The difference includes
all remaining implementation and comparison costs.

To inspect the current replay build from an x64 Developer PowerShell,
build it last so the generated C and object are from the replay build.

```powershell
. ./scripts/common.ps1
Build-PixyProgram bench/dns_bench.goose dns_replay '-O2 -Dpx_resolve=px_replay --stats --bce-lines'
$generated = Get-ChildItem $env:GOOSE_HOME/build/prog -Recurse -Filter dns_bench.c
Select-String -Path $generated.FullName -Pattern 'px_replay|dns_resolve_g|memcmp'
$objects = Get-ChildItem $env:GOOSE_HOME/build/prog -Recurse -Filter 'dns_bench*.obj'
foreach ($object in $objects) {
    dumpbin.exe /disasm $object.FullName | Set-Content "build/$($object.BaseName).asm"
}
```

The generated benchmark C shows the public call with literal port 443
and a comparison of 28 bytes per result. For example, the optimized
`main_g` disassembly had its measured batch between `px_now` at offsets
`089D` and `09A5`. Within the loop it loads 443 into `edx` at `0905`,
calls `px_replay`, checks status and count, and compares bytes with
`pcmpeqb` at `096C` and `0970`. The back edge at `099F` has no
runtime-state or wide-port branch in its loop. The benchmark compiler
reported eight of twelve index checks and three of four slice checks
elided across the generated program, including the output slice in the
timed caller. In the separate adapter object, `px_replay` calls
`memchr` and `MultiByteToWideChar` before the counted replay provider
and the two passes over the result list.

| Filter | PIXY ns/call | C ns/call | Difference of medians, ns |
| --- | ---: | ---: | ---: |
| Any | 48.31 | 42.82 | +5.49 |
| IPv4 | 43.49 | 38.36 | +5.12 |
| IPv6 | 45.65 | 40.64 | +5.02 |

The script writes `build/dns.csv`. For each [recorded batch](../bench/results/dns-windows-x64.csv)
divide elapsed microseconds by the call count and multiply by 1,000 for
nanoseconds. The figures describe local name resolution and short lists.
Remote DNS latency, cache misses and concurrent calls remain unmeasured.

### Matched C++ and Rust live controls

From the repository root in x64 Developer PowerShell, with the
`x86_64-pc-windows-msvc` Rust toolchain on PATH, run the optional benchmark.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-dns.ps1 -Supplemental -Trials 10
```

The [C++ driver](../bench/dns_cpp.cpp) compiles the one-pass C baseline
as C++17. The [Rust driver](../bench/dns_rust.rs) independently calls
the same Windows APIs and materializes the ordered answer in one pass.
All four implementations run in the same process with the same Winsock
startup reference. Each converts UTF-8 `localhost` using
`MultiByteToWideChar`, uses the requested family with no service or
protocol hint, calls `GetAddrInfoW`, and releases the result inside each
timed call. They supply port 443 and reuse a 16-endpoint output buffer.
They check the count, IP bytes, family, port, scope and order against
one common reference for each filter. All four reject an altered
reference port before warmup. The production PIXY path also guarantees
atomic output on failure. Winsock alone serves as the lookup-and-release
control with a preconverted name.

The optional libraries are built and loaded before measurement.
Dispatch into each driver happens once per batch, outside its timer.
PIXY, C and C++ use the repository's QPC microsecond clock. Rust uses
`Instant`, backed by QPC on Windows, and converts batch durations to
microseconds. Every live method warms up for 100 calls per filter and
runs 1,000 calls per trial. Ten trials evenly rotate the first of five
live methods and alternate the first of two replay methods. Replay
continues to compare PIXY and C on the same captured list. The default
benchmark, regression suites and PIXY library build without the optional
libraries or a Rust toolchain.

The [raw matched run](../bench/results/dns-supplemental-windows-x64.csv)
contains 210 batches measured on 2026-12-23 with the same CPU, Windows
build and Goose runtime as above, under the Balanced power plan. The
C++ driver used MSVC 19.52.37029 with `/TP /std:c++17 /O2 /EHsc /LD`.
The Rust driver used rustc 1.96.0 (`ac68faa20`, LLVM 22.1.2) with
`--edition 2024 --target x86_64-pc-windows-msvc --crate-type cdylib -C opt-level=3`.
The script writes `build/dns-supplemental.csv`. The values are medians
of ten trial means in microseconds per live lookup.

| Filter | Results | PIXY | C | C++ | Rust | Winsock |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Any | 2 | 221.96 | 237.19 | 225.92 | 246.65 | 222.51 |
| IPv4 | 1 | 208.57 | 215.80 | 211.36 | 224.10 | 214.41 |
| IPv6 | 1 | 221.86 | 212.06 | 221.80 | 215.85 | 206.95 |

These local results describe a warm hostname and short result lists.
Windows resolver latency and scheduling vary across batches. For each
filter the live trial ranges overlap among the methods.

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

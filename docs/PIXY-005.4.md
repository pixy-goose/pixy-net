# PIXY-005.4 · Windows hostname resolution

Based on `main` at `3c1d0a4` after [native UDP](PIXY-005.3.md). This
provisional number follows the shared foundation and UDP milestones.
The repository roadmap and open GitHub milestones assigned no next number.

- [x] Support explicit blocking hostname and numeric lookup for both IP families.
- [x] Preserve native errors, order, multiple results and IPv6 scope.
- [x] Use caller-owned destinations directly with TCP and UDP.
- [x] Verify native faults, memory safety and both transport regression suites.
- [x] Compare live and replayed Windows results with optimized native C.

See the [API](API.md#hostname-resolution), [architecture](ARCHITECTURE.md#windows-hostname-resolution)
and [decision proposal](DECISIONS.md#d008-windows-hostname-resolution).

## Verification

Tested locally on 2026-12-23 on Windows x64 build 26300, Goose v2026.6
(runtime `7dae532b125a`) and MSVC 19.52.37029. From the repository root
with the [Windows prerequisites](../README.md), run in PowerShell

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Stress
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Optimized -Stress
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/benchmark-dns.ps1 -Trials 6
```

Both six-pass stress runs passed with IPv4 and IPv6. The
[live tests](../tests/dns.goose) exercised unaligned guarded storage,
sub-slices, invalid inputs, sizing, filtered localhost, numeric hosts,
and saved results after buffer reuse and runtime stop. TCP transferred
bytes and UDP returned a datagram from the resolved address. The repeated
phase ran 12,000 lookups. The local handle samples at calls 10 and 500
were 101 in each run. The same suites exercised 2,400 TCP and 2,400 UDP
lifecycle iterations, large transfers, deadlines, cleanup and Python peers.

The [controlled resolver](../tests/dns_checks.c) checks seven native
errors with unrelated thread-local errors, empty and mismatched responses,
malformed records after a valid prefix, duplicate and scoped addresses,
and short buffers. It counts calls and releases and verifies the original
list head, including a simulated partial allocation on failure. Protected
pages guard the name and output at every input length from 1 to 254,
with both exact and insufficient destination capacities. The
[TCP harness](../tests/native_checks.c) checks the scoped destination,
deadline expiry, refused connection and failed rollback.

### AddressSanitizer

The standalone [safety program](../tests/dns_safety.c) ran the controlled
cases and 1,000 live calls with capacities 0–3 across all filters. MSVC
AddressSanitizer reported no memory errors. This instruments the native
adapter and harness. The Goose tests separately cover the language boundary.
After running the test script, use x64 Developer PowerShell with the
AddressSanitizer component installed.

```powershell
cl.exe /nologo /std:c17 /O2 /W4 /Zi /Fdbuild/dns_safety_compile.pdb /fsanitize=address /Fobuild/ /Febuild/dns_safety.exe tests/dns_safety.c tests/dns_bench_checks.c native/windows_dns.c native/windows_common.c ws2_32.lib
./build/dns_safety.exe
```

### Compiler and ABI

The installed [Goose reference](https://github.com/aardappel/goose/blob/v2026.6/docs/reference.md)
sections 15 and 24 cover typed indices and passing flat slices to C.
Use a fresh Goose cache after native changes as described in the
[foundation notes](PIXY-005.2.md#verification).

```powershell
goose build tests/dns.goose --offline --cc msvc -O2 --stats --bce-lines -o build/dns.exe
```

The generated C contained a pointer and signed 64-bit length for the
endpoint slice. The inline 16-byte IP field precedes three 32-bit fields.
The native header asserts the 28-byte stride and offsets. The optimized
Goose object and adapter inspected with `dumpbin /disasm` showed one
`px_resolve` call per lookup, unaligned 16-byte IPv6 loads and stores,
and a 28-byte destination advance. No per-result FFI or PIXY heap
allocation appeared. Windows manages its own result allocation.

With the mapped-address regression included, the compiler elided 23 of
47 index checks and 7 of 11 slice checks across the DNS test program,
including the fixed first-result access.
The resolver wrapper indexes no array. Typed indices require a grow-only
global array or global root field. Callers supply local mutable buffers.

The [benchmark record](BENCHMARKS.md#windows-hostname-resolution)
separates Windows latency from replay costs. The repository tests use
local resolution. The independent review also checked a successful
public hostname and an unresolved name against Winsock. Physical scoped
interfaces and resolver behavior on other systems remain unverified.

## Independent review and resolutions

The independent review approved [PR #8](https://github.com/pixy-goose/pixy-net/pull/8)
at `206a9e8` with four Low findings.

1. The [API](API.md#hostname-resolution) documents IPv4-mapped IPv6
   results on IPv6-only sockets. The numeric [loopback regression](../tests/dns.goose)
   preserved family 6, observed Winsock status 10049 for TCP and UDP,
   and verified both transports with the corresponding IPv4 destination.
2. The [benchmark preparation test](../tests/dns_bench_checks.c) failed
   on the reviewed revision when a two-record answer did not fit one
   slot. Preparation now publishes an answer only after successful
   materialization and releases the original head on every failure.
   The harness also frees the snapshot before reporting a failed timed
   batch. The fault test covers malformed, filtered, empty and failed
   captures and successful cleanup. A second preparation attempt during
   replay leaves the active list and its call count intact. Debug,
   optimized and native ASan checks passed.
3. The [replay compiler evidence](BENCHMARKS.md#windows-hostname-resolution)
   distinguishes the elided Goose checks from the adapter validation
   and result comparisons visible in the measured loop.
4. The [optional matched live controls](BENCHMARKS.md#matched-c-and-rust-live-controls)
   record separate C++ and Rust implementations with the same Windows
   resolution workload and output checks, including commands, versions
   and raw batches. The default benchmark and CI suite use the existing
   Goose and MSVC toolchain.

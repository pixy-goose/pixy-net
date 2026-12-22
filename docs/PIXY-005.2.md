# PIXY-005.2 · Shared native foundation

Based on `2f6927f`. Keep the Goose runtime, tokens and TCP behavior intact.
Goose ownership changes and datagram operations are outside this milestone.

- [x] Establish the merged TCP baseline in debug and optimized builds.
- [x] Split out lifecycle, rollback, the single ticket counter and the clock.
- [x] Key the Goose cache on native sources, headers and build sidecars.
- [x] Separate numeric addresses, nonblocking setup and readiness from TCP policy.
- [x] Verify cold builds, linker inputs, cache invalidation and full TCP regressions.
- [x] Merged in [PR #3](https://github.com/pixy-goose/pixy-net/pull/3) at `bb380c2`.

## Verification

The [TCP regression commands](PIXY-004.md#revision-verification) passed on
Windows x64 with Goose v2026.6 and MSVC 19.52.37029 at the baseline and
after both extractions. Each stage covered 2,400 IPv4/IPv6 cycles with
stable handle counts, 48 delayed readers, 12 large transfer passes and
two echo pairs. All 18 benchmark runs per stage completed and all six
corruption probes per stage rejected the bad echo.

Cold verbose builds showed one common object, one TCP object and one
`ws2_32.lib` entry in the package linker response. MSVC `dumpbin /symbols`
found the sole production `px_ticket` definition in the common object.
Goose compiles package C with `/O2` even for a debug program. The dedicated
[fault harness](../tests/native_checks.c) compiled both sources with
`/Od /Zi` in debug and `/O2` in optimized mode. It and the C benchmark
each link their own object separately from the package.

[Build scripts](../scripts/common.ps1) select a cache by relative path and
content of each native source, header and build sidecar. Changing each of
the ten inputs individually changed the key. In an isolated copy, changing
only a header constant changed the observed first ticket from 1 to 42 in
the package, debug harness and C benchmark builds. When building outside
these scripts, use a fresh `GOOSE_HOME` after changing included C files or
headers.

### TCP runtime isolation

The runtime isolation case in the [TCP error suite](../tests/errors.goose)
covers IPv4 loopback. It opens a live connection in each of two runtimes
and checks that stopping one runtime
invalidates its listener and both connected handles. The surviving runtime
must transfer a reply on its existing connection, accept a fresh connection
on its existing listener, transfer data on the new connection and stop
with zero live sockets.

The debug and optimized Windows x64
[stress suites](PIXY-004.md#revision-verification) passed on tree
`d9d1e8b0aa3ce8422f94155fc9456d6adcf50cbb`. The smoke suite
completed six IPv4 and six IPv6 loopback passes in each build mode.

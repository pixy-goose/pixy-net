# PIXY Net

PIXY is an independent, modular infrastructure ecosystem for the Goose
programming language. **PIXY Net** is its first development target and
focuses on networking.

## Project status

The [PIXY-002 feasibility audit](ARCHITECTURE.md#pixy-002-feasibility-audit)
has been reviewed. All eight Goose v2026.6 samples cited in the audit
passed on Windows x64. The audit's custom probes were temporary.
The audit predates the Windows implementation.

[PIXY-004](PIXY-004.md) implements a [synchronous TCP API](API.md) on
Windows x64 using Goose v2026.6. IPv4 and IPv6 loopback, reconnects,
error handling and large transfers passed local tests. Both families
also passed the [guarded partial EOF test](PIXY-004.md#guarded-partial-eof).
See the [measurements](BENCHMARKS.md) for the matched native C comparison.
The [seven review revisions](PIXY-004.md) merged in
[PR #2](https://github.com/pixy-goose/pixy-net/pull/2).
[PIXY-005.2](PIXY-005.2.md) extracted the shared Windows socket foundation
and passed local regression tests. TCP's public interface and ownership
model are unchanged. The extraction merged in
[PR #3](https://github.com/pixy-goose/pixy-net/pull/3).
Linux and macOS remain untested. Release scope and support for other
platforms are **TBD**.

The [native regression test](../tests/native_checks.c) checks that the
Windows TCP adapter returns `WSAENETDOWN` from the shared readiness
helper when `select()` fails after `recv()` would block, with zero bytes
transferred and a single receive attempt.

The [TCP reset test](PIXY-004.md#abortive-close-and-recovery) passed on
IPv4 and IPv6 loopback. The listener accepted a new connection after
each reset.

The [TCP runtime isolation regression](PIXY-005.2.md#tcp-runtime-isolation)
passed on IPv4 loopback in the debug and optimized Windows x64 stress
suites.

[PIXY-005.3](PIXY-005.3.md) adds [UDP datagrams](API.md#udp-datagrams)
on Windows x64. The feature branch starts at `674aa26` after
[PR #6](https://github.com/pixy-goose/pixy-net/pull/6). It supports
numeric IPv4 and IPv6, immediate attempts and bounded waits. See
[loopback measurements](BENCHMARKS.md#udp-loopback-comparison).
[PR #7](https://github.com/pixy-goose/pixy-net/pull/7) addresses the
[four independent review findings](PIXY-005.3.md#independent-review-and-resolutions).
The Windows stress suites passed. Short idle waits remain subject to
[Windows scheduling latency](BENCHMARKS.md#windows-timeout-distribution).
PR #7 merged at `3c1d0a4`.

[PIXY-005.4](PIXY-005.4.md) adds blocking Windows x64
[hostname resolution](API.md#hostname-resolution) after UDP. TCP and UDP
can use the same caller-owned IPv4 and IPv6 results. Debug and optimized
stress tests, native fault injection and AddressSanitizer checks passed
locally. The [measurements](BENCHMARKS.md#windows-hostname-resolution)
cover localhost and replayed results, with optional matched C++ and Rust
controls. The [independent review findings](PIXY-005.4.md#independent-review-and-resolutions)
were addressed on PR #8.

## Experimental asynchronous I/O

The Windows [completion driver](IOCP.md) supports overlapped UDP,
bounded batch delivery and socket retirement. Windows x64 debug and
optimized suites and native AddressSanitizer passed on loopback.
It works independently of a future scheduler.

## Design priorities

- **Performance** — Identify the workloads that matter and measure their cost.
- **Reliability** — Define expected behavior when operations fail.
- **Portability** — Make platform assumptions explicit and keep them localized.
- **Minimal dependencies** — Add a dependency only when its benefits justify the maintenance cost.
- **Clean APIs** — Keep common operations easy to use and failure modes easy to understand.

See [Architecture](ARCHITECTURE.md) for open questions and
[Decisions](DECISIONS.md) for agreed choices.

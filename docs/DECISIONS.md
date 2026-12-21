# PIXY decision log

This log records agreed choices. Unresolved technical questions belong in
[Architecture](ARCHITECTURE.md).

## D001 Independent ecosystem

**Accepted.** PIXY is an independent, modular infrastructure ecosystem for
the Goose programming language.

## D002 First development target

**Accepted.** Focus development on PIXY Net first. Other PIXY components
are outside the current scope.

## D003 Complete-modular architecture

**Accepted.** Use a complete-modular architecture for PIXY Net. The precise
module boundaries and implementation details are **TBD**.

## D004 Design priorities

**Accepted.** Evaluate design choices against performance, reliability,
portability, minimal dependencies, and clean APIs. See the
[design priorities](PROJECT.md#design-priorities) for guidance.

## D005 Windows TCP backend

**Accepted for PIXY-004.** Call a small Windows SDK adapter through
`extern fn`. Keep platform types, nonblocking readiness and immediate
Winsock error capture in C. Goose owns the API and transfer policy.
Use only system libraries on Windows x64.

Both paths in [the binding experiment](../bench/ffi.goose) worked.
Direct bindings required numeric constants and scratch storage sized
for the Windows ABI. The adapter can use SDK declarations. Measured
socket cycle times overlapped, so the choice rests on ABI correctness
and isolation. A direct-DLL echo client later verified real IPv4 I/O
using hand-declared address layouts and constants. See the
[measurements](BENCHMARKS.md).

## D006 Shared socket foundation

**Accepted for PIXY-005.2.** Build the shared and TCP Windows sources in
one Goose package. Keep Winsock types behind the native boundary. The
foundation provides readiness, while TCP interprets connect completion
and stream results. See [architecture](ARCHITECTURE.md#pixy-004-windows-tcp).

PIXY-005.1 verified that distinct Goose root owners can specialize shared
lifecycle functions. A C-only reference across separate packages failed
to link. One package keeps the native dependencies explicit and the
ticket generator unique. Its C sources compile together even when only
some of its native calls are used. The existing TCP owner remains intact.

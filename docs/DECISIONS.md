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

## D007 Windows UDP

**Proposed for PIXY-005.3, implemented for review.** Keep protocol-specific
Goose root owners and a shared, specialized [socket lifecycle](../native/owner.goose).
Continue [D006](#d006-shared-socket-foundation) with one Windows package
and a separate UDP translation unit. This compiles both adapters for
single-protocol programs and keeps one ticket generator. No new runtime
dependency is required.

Use fixed binary endpoints so callers can parse destinations once and
reply without text formatting. Expose one-datagram operations with an
immediate mode and a bounded wait. UDP preserves the native message-size
status, the available receive prefix and source information. A single
borrowed destination saves an extra copy but cannot recover the discarded
suffix. See [API semantics](API.md#udp-datagrams) and
[architecture](ARCHITECTURE.md#windows-udp).

The review retained the shared `select` implementation. The
[timeout measurements](BENCHMARKS.md#windows-timeout-distribution)
found similar wakeup latency with WSAPoll. A timer and event combination
would require a new notification lifecycle. Keep one absolute deadline,
no spin loop and no system timer changes. A higher-resolution backend
remains **TBD**.

## D008 Windows hostname resolution

**Proposed for PIXY-005.4, implemented for review.** Resolve explicitly
using the existing runtime's Winsock reference. Synchronous
[GetAddrInfoW](https://learn.microsoft.com/en-us/windows/win32/api/ws2tcpip/nf-ws2tcpip-getaddrinfow)
integrates Windows name policy without a new dependency. It occupies
the calling thread for a provider-controlled duration. Keeping this step
explicit preserves the meaning of socket timeouts. Asynchronous lookup
and cancellation remain **TBD**.

Write flat endpoint values into a caller-supplied slice. A second walk of
the Windows list makes capacity and validation failures atomic without a
staging allocation. Growing the slice after a sizing failure costs another
lookup. Reuse the UDP endpoint representation and add a binary TCP connect
path to preserve scopes and avoid text conversion. See the
[architecture](ARCHITECTURE.md#windows-hostname-resolution) and
[measurements](BENCHMARKS.md#windows-hostname-resolution).

## D009 Completion delivery and scheduling

**Proposed.** Keep operation and buffer ownership inside Net. Deliver
bounded batches to an application loop or a future scheduler. The
[feasibility study](ASYNC.md) records compiler constraints, Windows
ownership rules and the cost of cross-thread queues. Scheduling policy
and experimental coroutine types stay outside the transport API.

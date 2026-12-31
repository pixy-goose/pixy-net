# PIXY Net architecture

PIXY Net follows the **complete-modular** architecture recorded in
[D003](DECISIONS.md#d003-complete-modular-architecture).

The [async feasibility study](ASYNC.md) proposes how to separate
completion delivery in Net from scheduling in a future Runtime.

## Working interpretation (TBD)

The proposed goal is for modules to work together as a complete networking
solution while letting callers use only the parts they need. What counts as
complete depends on the [project scope](PROJECT.md).

## PIXY-004 Windows TCP

The [Goose package](../pixy_net.goose) owns socket lifetimes, checkable
handles and full-transfer loops. Each local runtime reuses slots and
checks a fresh process-wide ticket before accessing a native socket.
Copied handles lose access together when their slot closes.

The [Windows foundation](../native/windows_common.c) owns Winsock
startup and cleanup, failed-open rollback, the clock and the single
production ticket counter. It also supplies numeric IP conversion, local
port lookup, nonblocking and exclusive socket options and readiness waits.
The [TCP adapter](../native/windows_tcp.c) selects socket options and owns
listen, connect completion, accept, stream I/O, EOF and write shutdown.
Both compile in [one package](../pixy_net.build) with an
[internal header](../native/windows_internal.h). The existing
[Goose ABI](../native/abi.goose) uses scalar values and borrowed slices.
See [D005](DECISIONS.md#d005-windows-tcp-backend). Future platforms
need separate implementations and tests behind this boundary.

The adapter measures absolute microseconds using
[QueryPerformanceCounter](https://learn.microsoft.com/en-us/windows/win32/sysinfo/acquiring-high-resolution-time-stamps).
Goose widens the millisecond budget before scaling. The adapter checks
expiry before each nonblocking attempt, including after readiness waits.
On `WSAEWOULDBLOCK` the adapter uses
[select](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-select)
on that socket. Connect watches both write and exception sets and reads
`SO_ERROR`. Each transfer uses the caller's buffer and one absolute
deadline, including retries. The [API](API.md) exposes partial progress.
[Native checks](../tests/native_checks.c) exercise controlled clock and
readiness transitions. The [Goose test](../tests/native.goose) checks
borrowed sub-slices, guarded writes and scalar outputs across the ABI.
This synchronous model occupies the calling thread while it waits.
Multiplexing multiple connections on one thread is outside PIXY-004.

## Windows UDP

The [Goose entry point](../pixy_net.goose) imports the [UDP module](../udp.goose).
It has its own root owner, token type and endpoint value. A caller can
use either transport independently. One package builds the shared and
protocol-specific C sources and links Winsock. [D007](DECISIONS.md#d007-windows-udp)
records the trade-offs.

The [owner helpers](../native/owner.goose) specialize at compile time for
each root type. Each runtime has a free list, an active flag, a secondary
cleanup error and a table sized to peak occupancy. A fresh process-wide
ticket guards each adopted slot. Each successful startup holds a Winsock
reference independent of the other owners.

The slot layout stays fixed. Free slots have ticket zero and use `next`
as the free-list link. Owned slots have a nonzero ticket and reuse that
field for their state. A normal socket uses −1 and one retained after
a failed rollback uses `CLEANUP_ONLY` (−2). Public validation checks the
ticket and excludes cleanup-only slots. Stop visits both occupied states,
attempts all closes and preserves failed slots for retry. Only a successful
close clears the ticket and links the slot back into the free list.

The [UDP adapter](../native/windows_udp.c) shares address parsing, exclusive
bind setup, nonblocking mode, startup, close, rollback, port lookup, clock
and readiness with TCP. Only UDP interprets empty messages, truncation and
source addresses. Each send or receive crosses the [ABI](../native/abi.goose)
once. The adapter widens milliseconds before scaling and carries one
absolute deadline through would-block retries. A zero budget bypasses
the clock and wait. A positive budget rechecks expiry after each wait.
A successful attempt consumes or submits one message. There is no
full-transfer loop, EOF or write shutdown for UDP.

The caller lends a payload slice directly to Winsock. Endpoint conversion
uses 16 address bytes and scalar fields, keeping native address layouts
inside C. The adapter uses stack-local socket addresses, copies no payload
into a staging buffer and holds no references after return. The
[verification record](PIXY-005.3.md) covers the Goose and Windows boundaries.

## Windows hostname resolution

The [resolver](../dns.goose) accepts either transport's active root. It
borrows the existing Winsock lifetime and checks the wide port before
narrowing it. No socket, ticket, worker or resolver owner is created.
The [Windows adapter](../native/windows_dns.c) converts a bounded UTF-8
slice into a stack-local UTF-16 name, sets the address family hint and
requests addresses without a service or protocol. It uses the return
code from [GetAddrInfoW](https://learn.microsoft.com/en-us/windows/win32/api/ws2tcpip/nf-ws2tcpip-getaddrinfow)
directly. Conversion failures use the immediately captured Win32 error.

The adapter validates and counts matching records before filling a
[packed endpoint slice](../native/windows_dns.h) in provider order. It
releases each non-null head once with [FreeAddrInfoW](https://learn.microsoft.com/en-us/windows/win32/api/ws2tcpip/nf-ws2tcpip-freeaddrinfow)
on the common return path. Only owned bytes and scalars cross back to
Goose. The [shared destination conversion](../native/windows_internal.h)
packs either IP family for UDP send and TCP connect. Both TCP connect
paths use the same nonblocking socket setup, deadline, completion check
and rollback. See [D008](DECISIONS.md#d008-windows-hostname-resolution)
and [compiler evidence](PIXY-005.4.md#compiler-and-abi).

## PIXY-002 feasibility audit

Historical findings before PIXY-004. The current Windows implementation
supersedes the audit's open question about socket I/O.

**At audit time, native C calls worked on Windows x64. Socket I/O was unverified.**
The installed [v2026.6 release][release] has no socket API in its 17
[standard library sources][stdlib]. An offline check could not resolve
`import net`. [Sample 35][server] ran 10 scripted requests using
[experimental coroutines][coro] and simulated peers. The networking module
and readiness poll in the [design note][proposal] are proposals.

Audited 2026-12-21. `goose --version` reported runtime `7dae532b125a`.
`goose toolchain` selected MSVC 19.52.37029. Tests below used temporary
copies of the [release samples][samples] and small local probes. No sockets
were opened. Section numbers refer to the bundled v2026.6 documentation.

### Memory and ownership

- Variables own resizable values on compiler-assigned data stacks. Goose
  has no general-purpose heap for these values. Scope exit reclaims space
  without destructors. Pages can remain committed ([spec §1.2][spec],
  [`trim_memory()` in os][os]). Sample 02 kept a reference valid through
  growth to 100,000 items. The checker rejected returning a local reference
  and clearing an array while a slice was still in use.
- Slices borrow storage. An independent copy of an existing resizable
  value requires `copy` ([reference §§4, 7, 12–13][ref]). Ordinary
  [pool slots][pool] can be reused while old references still exist.
  **Experimental** `linear` handles enforce consumption on scope exits
  ([spec §5.5][spec]). Sample 33 released all slots. The checker rejected
  an unreleased pool handle and a `linear u64` field with no empty state.

### Structs, enums and interfaces

Sample 02 used structs with inline bounded arrays. Sample 05 exercised
fixed and variable tagged enums, `match` and case functions. The checker
rejected an `interface` declaration. Goose supports enum dispatch and
generics checked at specialization. It has no traits, inheritance or
vtables ([reference §§8–9, 18][ref]). PIXY's public API is **TBD**.

### Pointers and C interoperability

- Sample 24 called C via `extern fn`. Generated C used a pointer for
  `Stats&` and a data pointer plus `int64_t` length for a byte slice.
  A C probe modified the original slice in place. C may borrow arguments
  only during the call. The checker rejected `*u8` type syntax and a
  reference result from an extern ([reference §24][ref]).
- A packed Goose struct containing `u8` then `i32` measured 5 bytes versus
  8 in MSVC C. Explicit padding matched the size. Shared-library bindings
  rejected that padded struct by value ([spec §7.10][spec]). Callbacks and
  variadic calls require C adapters. Native layouts need individual checks.
- `GetCurrentProcessId` via `extern "kernel32"` worked under both `run` and `build`.
  Foreign addresses can travel as opaque `u64` values. [`ffi::bytes` and
  `ffi::cstr`][ffi] copy foreign data and trust its validity. Their
  output-buffer forms returned false for null in the probe.

### Threads and typed queues

`thread_spawn` starts a `thread_fn` with separate stacks and copies of
mutable globals. Sample 32 preserved the parent's pool state. Sample 23
matched its serial output. Arguments and messages are copied and must be
flat, with no embedded references or slices. The checker rejected slice
and `linear u64` messages ([reference §22][ref], [spec §11.2][spec]).

There is one queue per exact message type, unbounded by default. With
`qlimit<Job>(1)`, two calls to `qput` before spawning returned true then
false. Blocking `qget` delivered the first job. On an empty queue, `qpoll`
and timed `qget` returned a zero value and false. A message count limit
alone gives no fixed byte budget for variable-size messages. The runtime's
`gs_qput` allocates and copies **before** locking and checking capacity,
even on refusal ([implementation §6.8][impl]). Backpressure policy is **TBD**.

### Errors and cleanup

Sample 04 used multiple returns, optional references and `return … from`.
Goose has no built-in `Result` or language exceptions. The
[exception module][exception] implements typed handling with long-distance
returns. A probe caught error 13 after a `defer` ran once.

`defer` runs on normal and early returns. Abort, failed assertions and
`exit` skip it. A contained worker's deliberate abort made `thread_wait`
return false with a diagnostic. Foreign resources can remain open after
that failure ([reference §§16, 20, 22][ref]). Handle ownership and error
mapping are **TBD**.

### Native Windows sockets

**Build verified.** In a temporary [`24_call_c.build` sidecar][packages],
`c_headers_windows` included `call_c.h`. With `c_sources_windows` compiling
an SDK type check and `c_libs_windows = ["ws2_32"]`, MSVC's link response
included `ws2_32.lib` and the sample passed. With only the header and
library settings, the verbose link command omitted the library.
Windows SDK 10.0.26100.0's `winsock2.h` defines `SOCKET` as `UINT_PTR`.
The size check confirmed 8 bytes on x64. No Winsock function was exercised.

**Documented contract.** [WSAStartup][startup] returns its own error code.
Each success requires [WSACleanup][cleanup]. [Socket creation][socket]
signals failure with `INVALID_SOCKET`. Capture [WSAGetLastError][last-error]
immediately on the failing thread. Release sockets with
[closesocket][close] and avoid concurrent use during close.

### Linux and macOS portability

**Documented only.** The [prebuilt compilers][install] target Linux x64
(glibc 2.35+) and macOS Intel and Apple silicon (13.3+). `goose run`
needs libc headers or the Xcode command line SDK respectively. Native
builds need GCC or Clang. [Build settings][packages] accept `_linux` and
`_macos` suffixes. The emitted runtime uses pthreads on these paths.

[Linux][linux] and [macOS][mac] use integer descriptors, `-1` with
[`errno`][errno] on creation failure, and `close`. Neither platform was
run here. Native layouts, builds, I/O behavior and platform support remain
**TBD**.

### Build and test workflow

All eight samples passed `goose check <file> --offline`. The following
[CLI workflows][cli] were exercised in a temporary directory.

| Command | Observed result |
| --- | --- |
| `goose format --check <file>` | Returned 1 before formatting a probe and 0 afterwards. |
| `goose run <file> --debug --offline` | Samples 02, 04, 05, 33 and 35 passed. TinyCC rejected sample 32 and a queue-only probe. |
| `goose build <file> --offline -o <exe>` | Built samples 23, 24 and 32 with MSVC. Ran each executable separately. The queue probe passed with MSVC and MinGW GCC 15.2.0 on Windows. |
| `goose --emit-runtime runtime.c` | Exposed queue allocation, platform branches and foreign copy helpers for inspection. |

`goose test` returned “unknown command”. Goose's [upstream test suite][tests]
uses a Python runner in the compiler source tree. PIXY's test harness is **TBD**.

### Design choices open at the time of the audit

PIXY-002 left the platform boundary open. PIXY-004 subsequently exercised
both routes with real sockets and recorded [D005](DECISIONS.md#d005-windows-tcp-backend).

[release]: https://github.com/aardappel/goose/releases/tag/v2026.6
[stdlib]: https://github.com/aardappel/goose/tree/v2026.6/stdlib
[samples]: https://github.com/aardappel/goose/tree/v2026.6/samples
[server]: https://github.com/aardappel/goose/blob/v2026.6/samples/35_coro_server.goose#L1-L12
[coro]: https://github.com/aardappel/goose/blob/v2026.6/docs/reference.md#coroutines
[proposal]: https://github.com/aardappel/goose/blob/v2026.6/docs/design/coroutines.md#L1016-L1025
[spec]: https://github.com/aardappel/goose/blob/v2026.6/docs/goose_spec.md
[ref]: https://github.com/aardappel/goose/blob/v2026.6/docs/reference.md
[os]: https://github.com/aardappel/goose/blob/v2026.6/stdlib/os.goose#L8-L12
[pool]: https://github.com/aardappel/goose/blob/v2026.6/stdlib/slot_pool.goose#L1-L9
[ffi]: https://github.com/aardappel/goose/blob/v2026.6/stdlib/ffi.goose
[exception]: https://github.com/aardappel/goose/blob/v2026.6/stdlib/exception.goose
[impl]: https://github.com/aardappel/goose/blob/v2026.6/docs/implementation.md#L5821-L5832
[packages]: https://github.com/aardappel/goose/blob/v2026.6/docs/packages.md#L98-L122
[startup]: https://learn.microsoft.com/en-us/windows/win32/api/winsock/nf-winsock-wsastartup
[cleanup]: https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsacleanup
[socket]: https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-socket
[last-error]: https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsagetlasterror
[close]: https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-closesocket
[install]: https://github.com/aardappel/goose/blob/v2026.6/README.md#install-a-release
[linux]: https://man7.org/linux/man-pages/man2/socket.2.html
[mac]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/socket.2.html
[errno]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/intro.2.html
[cli]: https://github.com/aardappel/goose/blob/v2026.6/docs/command_line.md
[tests]: https://github.com/aardappel/goose/blob/v2026.6/docs/testing.md#running-the-suite

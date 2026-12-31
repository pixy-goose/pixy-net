# PIXY Net API for Goose v2026.6

Use a local checkout and import `pixy_net` from the program's root file.
See [hostname resolution](#hostname-resolution) and [UDP datagrams](#udp-datagrams).
The TCP example
below uses a path relative to that file. Build with `goose build` and MSVC on
Windows x64. The package sidecar selects the Windows adapter and Ws2_32.

```goose
import pixy_net from "../pixy-net";

fn main() {
    var net = tcp::Runtime {};
    let err = net.start();
    if err != tcp::OK {
        print("startup failed ", err);
        if net.cleanup_error() != 0 { print("retry cleanup ", net.stop()); }
        return;
    }
    defer {
        if net.cleanup_error() != 0 { print("rollback failed ", net.cleanup_error()); }
        let cleanup = net.stop();
        if cleanup != tcp::OK { print("cleanup failed ", cleanup); }
    }
    let listener, status = net.listen("127.0.0.1", 0);
    if status != tcp::OK { print("listen failed ", status); return; }
    let port, result = net.local_port(listener);
    if result == tcp::OK { print("listening on ", port); }
}
```

## Ownership

For TCP, use one local `tcp::Runtime` per owner. Start it once, check each result,
close sockets promptly and stop the runtime on all return paths. A
`tcp::Socket` is a copyable token. Copies share one lifetime. Reusing a
closed slot does not revive old tokens. Treat fields as internal. Never
copy runtime state, share it between workers or use the native ABI directly.
An abort or process exit can skip `defer`. Handle expected failures as values.

For either protocol, a failed open whose rollback also fails leaves a
cleanup-only slot. Public socket operations reject it with `CLOSED` and
`valid` returns false, even for a token with the exact index and ticket.
Only `stop()` retries that close. Check `cleanup_error()` for the secondary
failure. A successful stop clears it.

Both protocols return `INVALID` for malformed numeric text and the original
Winsock status for a native address conversion failure.

## Operations

TCP calls below use Goose method syntax on a mutable runtime. Status is an
`i32`. A pair returns the value first and status last. An unsuccessful
open returns an invalid socket. Ports and byte counts use `i64`.

| Call | Result and behavior |
| --- | --- |
| `start()` | Status. Acquires a Winsock startup reference. |
| `listen(host, port, backlog = 128)` | Socket, status. Positive `i32` backlog. Port zero requests an ephemeral port. |
| `local_port(s)` | Port, status. Available on listeners and streams. |
| `connect(host, port, ms)` | Connected socket, status. Port 1–65535. |
| `connect_endpoint(peer, ms)` | Connected socket, status. Uses one binary destination including its IPv6 scope. |
| `accept(listener, ms)` | New stream, status. Listener remains open. |
| `send(s, src, ms)` | Count, status. One successful send at most. |
| `send_all(s, src, ms)` | Count, status. Continue until all bytes have been submitted or an error occurs. |
| `receive(s, dst, ms)` | Count, status. Returns as soon as bytes are available. |
| `receive_exact(s, dst, ms)` | Count, status. Fill the destination or return the prefix and error. |
| `shutdown_write(s)` | Status. Send FIN after pending data. Reading can continue. |
| `valid(s)` | Boolean. Checks local ownership and lifetime only. |
| `close(s)` | Status. On success releases the slot and invalidates every copy. |
| `cleanup_error()` | First secondary Winsock cleanup failure, or zero. Cleared on successful stop. |
| `stop()` | Status. Attempts all live closes before releasing Winsock. Retry on failure. |

If startup, listen, connect or accept fails, its status preserves the primary
error. Check `cleanup_error()` for a second failure during rollback. The
runtime retains any unclosed socket for `stop()` without exposing a token.
Even after failed startup, call `stop()` if `cleanup_error()` is nonzero
to balance the startup reference before restarting. Explicit close and stop
failures are returned directly.

Pass numeric IPv4 or IPv6 text as `const u8[:]` to `listen` and `connect`.
These calls reject hostnames, brackets and zone IDs. Resolve names explicitly
and pass one result to `connect_endpoint`. Use separate listeners for each
family. TCP_NODELAY is enabled on streams.

## Hostname resolution

Call `dns::resolve(r, host, port, dst, family = dns::ANY)` with a started
`tcp::Runtime` or `udp::Runtime`. The result is an `i64` count and an `i32`
status. Use `dns::IPV4` or `dns::IPV6` to restrict the results. The Windows
resolver accepts hostnames and numeric IP addresses. Supply 1–254 UTF-8
bytes as `const u8[:]`, without a terminating or embedded NUL, and a numeric
destination port from 1 to 65535 as `i64`. Windows controls name syntax,
search suffixes, cache, hosts file, DNS and address ordering.

For example, given a started TCP runtime `r` and a server on IPv4 loopback,
this function tries the first address and returns the connection and status.

```goose
fn connect_local(r: tcp::Runtime&, port: i64) -> tcp::Socket, i32 {
    var peers: dns::Endpoint[8] = [dns::Endpoint {}; 8];
    let count, err = dns::resolve(r, "localhost", port, peers, dns::IPV4);
    if err != dns::OK { return tcp::Socket {}, err; }
    return r.connect_endpoint(peers[0], 2000);
}
```

On success, `dst[..count]` contains every matching address in Windows order,
including duplicates. Each `dns::Endpoint` is a [UDP endpoint](#udp-datagrams)
with its own bytes, supplied port and IPv6 scope. Pass it directly to TCP
`connect_endpoint` or UDP `send_to` on a socket of the matching family.

An IPv4-mapped IPv6 result such as `::ffff:127.0.0.1` retains family 6.
Windows requires a dual-stack socket to use it. PIXY's IPv6-only TCP and
UDP sockets reject it with a native address error. Use the corresponding
IPv4 endpoint (for example, resolve `127.0.0.1` with `dns::IPV4`) and an
IPv4 socket for UDP. See Microsoft's [dual-stack socket rules](https://learn.microsoft.com/en-us/windows/win32/winsock/dual-stack-sockets).

The caller chooses the address and any fallback policy. A saved value
survives buffer reuse and runtime shutdown. Windows releases its list
inside the call. The caller owns the destination slice and needs no release
operation. The unused tail and, on any error, the entire slice stay intact.

| Status | Count and meaning |
| --- | --- |
| `dns::OK` (0) | Positive number of endpoints written. |
| `dns::INVALID` (−1) | Zero. Empty, oversized or NUL-containing input, invalid port or unknown family filter. |
| `dns::STATE` (−5) | Zero. Runtime inactive. |
| `dns::NO_SPACE` (−7) | Required capacity for this answer. A zero-length slice also gives this sizing result. Retry with more space. A fresh lookup can return a different count. |
| `dns::NO_ADDRESS` (−8) | Zero. Successful provider response with no matching IP addresses. |
| `dns::BAD_RESULT` (−9) | Zero. A matching native address is absent, short or inconsistent with its family. |
| Positive | Zero. Original resolver error such as 11001 or 11002, or Win32 conversion error such as 1113 for malformed UTF-8. |

**Blocking and cancellation.** The calling thread waits for synchronous
Windows resolution, including provider retries. PIXY offers no lookup
deadline or cancellation. TCP and UDP timeouts start with their respective
socket operations. A caller that must keep servicing work can use a separate
worker with its own runtime and pass back endpoint values. Abandoning a
wait for that worker leaves its lookup running. Let the call return before
reusing its buffer or stopping its runtime.

## Transfers and errors

Timeouts are positive `i32` milliseconds. A synchronous call waits on
nonblocking sockets. A full transfer uses one deadline across retries.
The adapter checks the deadline before each connect, accept, send or
receive attempt and on wakeup from a pending connect. A retry cannot start
at or past expiry. A successful attempt started in time keeps its result.
Timer granularity and scheduling can delay return. This is a wait budget,
not a hard real-time guarantee. Send takes
`const u8[:]`, receive takes writable `u8[:]`. No buffer is retained.
An empty slice succeeds with zero bytes on a valid stream. TCP carries
bytes without message boundaries. A successful send confirms local
acceptance only.

| Status | Meaning |
| --- | --- |
| `tcp::OK` (0) | Success. Single transfers can return short counts. |
| `tcp::INVALID` (−1) | Invalid address, port, backlog or timeout. |
| `tcp::TIMEOUT` (−2) | Local wait budget expired. Inspect the count before retrying. |
| `tcp::EOF` (−3) | Peer ended its write side. Consume any returned prefix first. |
| `tcp::CLOSED` (−4) | Invalid, stale or foreign handle. |
| `tcp::STATE` (−5) | Runtime state or socket kind is wrong for this operation. |
| Positive | Native Winsock error code, including refused connections and resets. |

After a partial write, retry only `src[count..]` if the error permits it.
When `receive_exact` returns a partial read, including `tcp::EOF`, only
`dst[..count]` contains newly received bytes. The suffix `dst[count..]`
and bytes outside the supplied slice retain their original values.
For a graceful exchange,
finish sending, call `shutdown_write`, read through EOF and then close.
The example server sees the client's FIN before sending its own. A FIN
from the client only ends its writes. Neither that FIN nor a successful
`stop()` confirms that the client read the echo. Windows
[warns of possible pending data loss during process cleanup](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsacleanup).
If delivery matters, exchange an application acknowledgement before the
receiver closes its write side. Bound the wait and handle timeout or reset.
See the runnable [server](../examples/echo_server.goose) and
[client](../examples/echo_client.goose).

## Asynchronous UDP

The experimental [Windows completion API](IOCP.md) uses dedicated
sockets. It can reuse an existing UDP endpoint value.

## UDP datagrams

Use a local `udp::Runtime` and copyable `udp::Socket` tokens. Each runtime
owns its own slots. The same [ownership rules](#ownership) apply to
UDP, including checking `cleanup_error()` after a failed bind or startup
and retrying `stop()` on cleanup failure. TCP and UDP use distinct types.
Only the owning runtime can operate on a live token. Close and successful
stop invalidate all copies.

| Call | Result and behavior |
| --- | --- |
| `r.start()`, `r.stop()`, `r.close(s)` | Status. Stop attempts all remaining closes before releasing Winsock. |
| `r.valid(s)`, `r.cleanup_error()` | Lifetime check and first secondary cleanup failure, respectively. |
| `r.bind(host, port)` | Socket, status. Numeric IPv4 or IPv6, port 0–65535. Use zero for an ephemeral port. Bind senders too. |
| `r.local_port(s)` | Assigned port as `i64`, status. |
| `udp::endpoint(host, port)` | Reusable destination, status. Numeric address, port 1–65535. |
| `r.send_to(s, peer, src, ms)` | Count, status. Submit one datagram from `const u8[:]`, including an empty slice. |
| `r.receive_from(s, dst, ms)` | Count, sender, status. Consume at most one datagram into writable `u8[:]`. |

Hosts are `const u8[:]` and port arguments are `i64`. Bind separate sockets
for each family. Supply an endpoint of the matching family. Parse it once
outside a loop or pass a received endpoint directly to `send_to`. The
[echo example](../examples/udp_echo.goose) replies to several senders.
A `udp::Endpoint` stores `family` (4 or 6), `port` in host byte order,
`scope` (IPv6 scope ID) and `ip` (16 network-order octets, IPv4 first
four with zero padding). It owns its bytes. Numeric input excludes
brackets and zone suffixes. The adapter preserves a received IPv6 scope
for replies. Scoped networks have only been simulated.

Timeouts use `i32` milliseconds. Zero requests one immediate nonblocking
attempt. A positive value gives one synchronous wait budget across all
retries. Checks use a monotonic microsecond clock before each attempt.
After a late readiness wake, an expired call returns `TIMEOUT` before
another receive can consume the queued packet. A successful attempt
started in time keeps its result. Counts are `i64` and status is `i32`.

**Short waits on Windows.** The deadline limits when attempts can start.
Timer granularity and thread scheduling can delay the return. On the
[measured system](BENCHMARKS.md#windows-timeout-distribution), idle
1 ms and 5 ms receives both took about 15.7 ms at the median. The same
caveat applies to TCP waits through the shared readiness helper.
Use zero-timeout UDP calls when an existing event loop already controls
when to try. Avoid continuously polling an idle socket.

| Status | Meaning |
| --- | --- |
| `udp::OK` (0) | A send accepted the full packet locally. On receive, zero bytes means a real empty datagram. |
| `udp::INVALID` (−1) | Invalid numeric address, port, endpoint shape or negative timeout. |
| `udp::TIMEOUT` (−2) | Wait budget expired before a successful attempt. |
| `udp::CLOSED` (−4) | Invalid, stale or foreign socket token. |
| `udp::STATE` (−5) | Runtime is in the wrong state. |
| `udp::SHORT_SEND` (−6) | Unexpected short native send. The returned count is the native result. No suffix is sent. |
| `udp::WOULD_BLOCK` (10035) | Immediate attempt could not proceed. |
| `udp::MESSAGE_SIZE` (10040) | Oversized send or a truncated receive. |
| Other positive | Winsock error, including a possible 10054 after an ICMP port unreachable. |

A [send](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-sendto)
above 65,507 bytes for IPv4 or 65,527 for IPv6 is rejected with count zero.
A provider or path can impose a smaller limit. No automatic fragmentation
into multiple messages or application retry is attempted. UDP provides
no delivery, order or duplicate-suppression guarantee.

A truncated [receive](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-recvfrom)
returns the copied prefix length, the sender when supplied by Winsock and
`MESSAGE_SIZE`. The rest of that packet is discarded. A zero-capacity
destination consumes a nonempty packet with count zero and `MESSAGE_SIZE`.
Use a large enough buffer when the entire payload matters. A sender with
family zero is unavailable. Other receive failures return count zero and
an empty endpoint. No caller buffer is retained.

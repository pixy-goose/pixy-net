# Experimental Windows datagram completions

The [Goose module](../iocp.goose) is part of the Windows x64 package.
It provides a caller-driven completion port independent of synchronous
TCP, UDP and DNS. It schedules no tasks. The API is experimental.

## Calling contract

- `let p, err = iocp::start(capacity)` creates one port on the calling
  thread with 64 payload slots of 1 to 65,535 bytes each (default 2,048).
  Another start on that thread returns `STATE`. Other threads can start
  their own independent ports. All calls, including stop, belong to the
  creating thread. A copied token shares the same lifetime. Do not edit
  token fields. Stopping before thread exit is mandatory.
- `let s, bound, err = p.bind(host, port)` binds a numeric IPv4 or IPv6
  address, with 0 or an omitted port requesting an ephemeral port.
  Up to 16 sockets share the port. Post work with `p.receive(s)` or
  `p.send_to(s, peer, src)`, using a matching [UDP endpoint](API.md#udp-datagrams).
  Each returns a request and status. Zero accepts the request and owes
  one completion while polling continues. A rejected submission produces
  no event. Source bytes can be reused immediately.
- `let n, err = p.poll(events, ms)` dequeues up to 32 records into a
  nonempty `iocp::Event[:]`. Zero milliseconds polls immediately. A
  timeout leaves all requests pending. Process only `events[..n]`.
  Match by request identity. Each event contains the socket, request,
  kind (`RECEIVE` or `SEND`), count, status and a sender on successful
  receives. Check individual statuses even when the batch succeeds.
- Each successful receive, including an empty datagram, holds its slot.
  `p.take(event.request, dst)` copies exactly the reported bytes and
  releases it. A short destination returns `FULL` without writing or
  releasing. `p.discard(event.request)` releases without copying.
  `p.reply(event.request)` submits the same bytes to the original sender
  from that socket and returns a new request and status. Successful
  submission consumes the old token. On failure, take or discard it.
  Sends and failed receives release their slots during dequeue. An
  oversized datagram can fail immediately or at completion. No truncated
  prefix is exposed. A successful send confirms local acceptance only.
- `p.retire(s)` closes the socket. Outstanding results for it become
  `CLOSED` with zero bytes, including packets queued before retirement.
  Previously delivered receives can still be taken or discarded. Other
  sockets stay live. No individual cancellation or operation deadline is
  provided. Use separate sockets when cancellation domains must differ.
- `p.stop(ms)` closes all sockets, discards outstanding results and
  drains notifications before releasing the port, Winsock reference and
  storage. A nonnegative budget covers the drain wait. On timeout or
  cleanup failure retry stop on the same thread. A valid stop attempt
  ends ordinary use. A failed start with nonzero port token or a failed
  bind with nonzero `p.cleanup_error()` retains ownership only for
  cleanup. Read the secondary error and retry stop. Always handle errors
  as values. Aborting a worker can leak native state.

Status codes are 0 for success, -1 for invalid arguments, -2 for timeout,
-4 for a closed or stale resource, -5 for the wrong port or state, -6
for a short send and -7 for full storage or a short destination. Positive
values carry native Windows errors. These synchronous submission and poll
calls never retain a Goose pointer.

## Implementation and verification

The [adapter](../native/windows_iocp.c) associates overlapped UDP sockets
with a private [IOCP](https://learn.microsoft.com/en-us/windows/win32/fileio/i-o-completion-ports).
A single allocation holds 64 request records of 112 bytes and a separate
contiguous payload region. Sends pack addresses directly into each
request's IPv4/IPv6 union. See [measurements and generated code](BENCHMARKS.md#windows-iocp-datagram-loops).
A free list and the slot bits of a fresh process ticket give
constant-time access. The thread-local owner validates the full identity
before touching an operation. In-flight slots are stable even on
immediate success. The driver leaves completion suppression disabled.
The kernel can use address, flags and buffer storage until dequeue.

[Batch delivery](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-getqueuedcompletionstatusex)
uses one FFI call. On nonzero overlapped status the live socket provides
the [individual Winsock result](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsagetoverlappedresult).
[Closing](https://learn.microsoft.com/en-us/windows/win32/winsock/overlapped-i-o-and-event-objects-2)
isolates cancellation from further socket use. A stale completion cannot
access a newly bound socket in the same index. Shutdown counts undelivered
packets independently of slots held by callers.

Run the [debug and optimized suites](../README.md#build-and-test).
Both passed on Windows x64, Goose v2026.6 and MSVC 19.52.37029.
The [live cases](../tests/iocp_test.goose) exercised binary replies,
guards, empty packets, stale tokens, owner isolation, capacity, timeout
and shutdown. IPv4 and IPv6 ran. One local run drained 64 canceled
requests in two batches. Batch size depends on timing.
The [controlled tests](../tests/iocp_faults.c) cover creation, association,
submission, failed reply recovery, retirement during delivery, close,
drain and cleanup failures, live truncation and 128
protected-page rounds. From x64 Developer PowerShell after the suite,
repeat the native AddressSanitizer check with

```powershell
cl.exe /nologo /std:c17 /W4 /WX /O2 /Zi /fsanitize=address /DPIXY_STANDALONE /Fobuild/ /Fdbuild/asan.pdb /Febuild/io_safety.exe tests/iocp_faults.c ws2_32.lib
./build/io_safety.exe
```

The native test passed. A separate local ASan client repeatedly opened
all 16 sockets, posted 63 receives, sent from a guarded buffer and
stopped with outstanding work. It completed 150 cycles with handle
samples of 104 at both cycles 10 and 150. The client was a review probe. Windows loopback is the verified scope. Physical
networks, provider variations and async TCP remain unverified.

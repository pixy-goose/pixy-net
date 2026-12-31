# Async networking feasibility and boundaries

This is the next engineering sequence after the synchronous milestones.
It applies to Windows x64 and Goose v2026.6 (runtime `7dae532b125a`).
The compiler measurements are observations. The following design is
proposed for review under [D003](DECISIONS.md#d003-complete-modular-architecture).

## Compiler evidence

Run both [regression configurations](../README.md#build-and-test), then
in a Developer PowerShell at the repository root run

```powershell
python.exe -I -B tests/async_rejections.py
. ./scripts/common.ps1
Build-PixyProgram tests/async_probe.goose async_probe '-O2 --stats --bce-lines'
goose --emit-runtime build/runtime.c
Get-ChildItem "$env:GOOSE_HOME/build/prog" -Recurse -Filter async_probe.obj |
    ForEach-Object { dumpbin.exe /disasm $_.FullName > build/async_probe.asm }
```

The [positive probe](../tests/async_probe.goose) exercises these properties
on MSVC 19.52.37029. The [negative cases](../tests/async_rejections.py)
check the specific compiler diagnostics. See the installed
[reference](https://github.com/aardappel/goose/blob/v2026.6/docs/reference.md)
sections 15, 17, 22 and 24.

| Observation | Engineering consequence |
| --- | --- |
| One [C call](../tests/async_probe.c) filled an interior slice with two 16-byte records. Guards survived. A failed event preceded the awaited success. | Batch flat metadata. Match by identity even if events arrive out of order. Check size, offsets and stride for each actual ABI. |
| The experimental frame yielded its ticket and resumed with a copied result. An expandable local live across yield failed checking. Frames can be copied. | Keep owner and buffers outside the frame. Only the scheduler should resume a waiting task, once per wait. A copied frame confers no ownership. |
| A worker observed the original queued ticket after the caller mutated its copy. Its global write stayed local. Limit one rejected the second enqueue. Slice messages failed checking. | Assign each port a stable owner thread. Keep payloads off typed queues. Reserve queue space or explicitly handle refusal for control traffic. |
| A reference result from an extern was rejected. The FFI contract limits borrowed arguments to the call. | Stack growth and scope reclamation are incompatible with retaining a slice in Windows. Use native storage for outstanding operations. |
| The global grow-only index compiled. A local array index type was rejected. The optimized probe elided 12/12 index and 1/1 slice checks, including the typed access in `add`. | Fixed local batches and bounded iteration suit Net. A scheduler may use typed global pool indices. Recycled slots still need identity checks. |

Generated C passed a slice to `fill_batch` and a 16-byte message to
`gs_qput`. The optimized object called the former once and the latter
twice. In emitted runtime C, `gs_qput` allocates and copies before testing
the queue limit under a mutex. Refusal still pays those costs. The
probe's eliminated bounds checks give no guarantee for other programs.

## Proposed module boundary

- **PIXY Net** owns transport semantics, checked socket and operation
  identities, bounded submission, result delivery and cleanup. An
  application can drive it from a plain loop. Keep synchronous TCP,
  UDP and blocking DNS available independently.
- **Windows backend** owns Winsock, port and associated sockets, native
  buffers and one stable OVERLAPPED per accepted request. Keep control
  metadata dense and payloads separate. Reuse a fixed pool with constant
  time acquisition. Backpressure returns to the caller at capacity.
- **Future PIXY Runtime** owns task frames, run queues, timers, fairness,
  thread placement and scheduling. It chooses the next wait budget and
  drains a bounded batch before returning to runnable tasks. Net never
  invokes a Goose continuation. A late result may need disposal even
  after a user's deadline. The task wakeup mechanism remains **TBD**.

## Windows operation rules

1. Use a private [completion port](https://learn.microsoft.com/en-us/windows/win32/fileio/i-o-completion-ports)
   per owner and associate sockets before submission. Leave completion
   suppression disabled. Reject synchronous initiation errors other than
   `WSA_IO_PENDING` immediately. Both pending and immediate success keep
   storage until the packet is dequeued. No callback reentry.
2. A [batch dequeue](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-getqueuedcompletionstatusex) can deliver mixed success and failure.
   Inspect each operation independently. A timeout leaves all operations
   intact. The native table must retain addresses, flags and payloads
   through completion. Keep a completed receive reserved until consumed,
   explicitly discarded or handed back for another native operation.
3. [CancelIoEx](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-cancelioex) requests cancellation. Even success
   cannot authorize immediate buffer reuse. A completion may have won
   the race. Follow [Winsock guidance](https://learn.microsoft.com/en-us/windows/win32/winsock/overlapped-i-o-and-event-objects-2)
   and retire a socket by [closing it](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-closesocket).
   Document how outstanding results are discarded. Drain packets before
   freeing storage or releasing Winsock. Retain failed cleanup for retry.
4. Start with UDP so packet boundaries, empty payloads and operation
   identities are directly observable. Measure actual loopback I/O
   separately from notification costs. Gate stream support on partial
   transfer, EOF, connect/accept context and shutdown tests. Async name
   lookup, other platforms and a stable cross-platform API remain **TBD**.

A bounded copy at a Goose payload boundary buys a safe lifetime. Where
the payload is unchanged, a native receive-to-send handoff can avoid
that copy. No task framework, pinned Goose memory, worker per socket
or general-purpose allocator is required on the operation path.

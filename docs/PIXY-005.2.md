# PIXY-005.2 · Shared native foundation

Based on `2f6927f`. Keep the Goose runtime, tokens and TCP behavior intact.
Goose ownership changes and datagram operations are outside this milestone.

- [x] Establish the merged TCP baseline in debug and optimized builds.
- [x] Split out lifecycle, rollback, the single ticket counter and the clock.
- [x] Key the Goose cache on native sources, headers and build sidecars.
- [ ] Separate numeric addresses, nonblocking setup and readiness from TCP policy.
- [ ] Verify cold builds, linker inputs, cache invalidation and full TCP regressions.
- [ ] Open a focused PR for review.

## Verification

Run the [TCP regression commands](PIXY-004.md#revision-verification) from
the repository root after each extraction. Keep the fault-injection harness
as a separate program-owned C source. Goose v2026.6 compiles package C
with MSVC `/O2` even for a debug program. The dedicated debug harness
compiles the same implementation with `/Od /Zi` and controlled Winsock
calls. The C benchmark also builds separately. Neither harness links a
second copy of the production package.

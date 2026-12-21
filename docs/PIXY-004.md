# PIXY-004 · Native TCP on Windows x64

- [x] Verify and merge documentation PR #1, sync main and branch from 2d2f61e.
- [x] Exercise direct and adapted Winsock calls, measure overhead and choose a backend.
- [x] Implement lifecycle, numeric endpoints, listeners, connections and bounded transfers.
- [x] Exercise IPv4, IPv6, timeout, refusal, stale handles and repeated cleanup.
- [x] Run echo examples, failure cases, partial transfers and repeated cleanup tests.
- [x] Compare latency and throughput with native C and record the methodology.
- [x] Verify the Windows workflow, document the [API](API.md) and update [project status](PROJECT.md).
- [x] Push tested commits and open [PR #2](https://github.com/pixy-goose/pixy-net/pull/2) for independent review.

## Review checkpoint

Both local build configurations passed. GitHub's first Windows checkout
converted Goose sources to CRLF. Pinning LF in `.gitattributes` resolved
the format failure. The test commands are in the [README](../README.md).
The [benchmark report](BENCHMARKS.md) includes the observed variance.

Next step is independent review. No automatic merge or release.

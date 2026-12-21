# PIXY-004 measurements

## Direct bindings and C adapter

Windows x64, Goose v2026.6, MSVC 19.52.37029, default optimized build.
From the repository root with a `build` directory, run
`goose build bench/ffi.goose --offline -o build/ffi.exe` then
`.\build\ffi.exe`. The program alternates order across six pairs. Discard
the first pair. Divide each elapsed time by its call count and take the
median of the five remaining observations.

| Path | 2,000,000 htons calls, ns/call | 2,000 socket + close cycles, µs/cycle |
| --- | ---: | ---: |
| Goose DLL binding | 2.70 | 31.32 |
| Goose to C adapter | 3.00 | 28.82 |

Both checksums were 65530808320. The first column includes loop, conversion
and function cost. It does not isolate a pure FFI penalty. Cycle times
varied across runs and included OS costs. This probe transfers no data.

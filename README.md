# PIXY Net

A synchronous TCP package for Goose v2026.6 on Windows x64. The TCP API
and [shared socket foundation](docs/PIXY-005.2.md) have merged. No release or production readiness is implied.

## Build and test

Install the [Goose v2026.6 Windows x64 archive](https://github.com/aardappel/goose/releases/tag/v2026.6)
and put its directory on PATH. Install Visual Studio Build Tools with
MSVC x64 and the Windows SDK. The test peers use Python 3.10+ on PATH
(standard library only). From the repository root in PowerShell run

```powershell
goose toolchain
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/test.ps1 -Optimized
```

The scripts check formats and types, build offline under `build/`, and run
bounded tests on loopback using OS-assigned ports. They exercise both IP
families, errors, 100 connection cycles per family, short transfers, a
16 MiB plus one byte binary payload and separate echo processes. The IPv6
case reports a skip if the family or loopback address is unavailable.
The suite also checks the native ABI, simulated deadline and cleanup
failures, resets and delayed readers. Append `-Stress` to either test
command to run five additional passes of the lifecycle, error, transfer
and delayed-reader tests.

## Run the examples

After the tests, run `.\build\echo_server.exe 9000` and then
`.\build\echo_client.exe 9000` in a second terminal. The server listens on
127.0.0.1, prints its port, accepts one client within 30 seconds and exits
after echoing the stream. Omit the server port for an ephemeral port.
The client checks the bytes and prints `Echo: Hello from PIXY Net`.

## Use the package

In a program next to a `pixy-net` checkout, add
`import pixy_net from "../pixy-net";` and build with
`goose build path/to/program.goose --offline --cc msvc`. Adjust the
relative import to point at the directory containing `pixy_net.goose`.

See the [TCP API](docs/API.md) for timeouts, lifetime rules and partial
results. [Benchmark notes](docs/BENCHMARKS.md) explain how to reproduce
the three-client comparison. [Project status](docs/PROJECT.md) and
[architecture](docs/ARCHITECTURE.md) track scope and remaining limitations.



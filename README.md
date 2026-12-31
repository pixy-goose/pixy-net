# PIXY Net

TCP, [native UDP](docs/PIXY-005.3.md) and [hostname resolution](docs/API.md#hostname-resolution)
for Goose v2026.6 on Windows x64. Both transports use the
[shared socket foundation](docs/PIXY-005.2.md). Resolution blocks the
calling thread and has no cancellation or timeout. No production release yet.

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
The UDP tests cover message boundaries, empty packets, sender addresses,
truncation, size limits, timeouts, lifetime and independent Python peers.
Resolver tests use localhost, numeric inputs and controlled Windows
responses, so CI can run without public DNS.
The suite also checks the native ABI, simulated deadline and cleanup
failures, resets and delayed readers. Append `-Stress` to either test
command to run five additional passes of the lifecycle, error, transfer
and delayed-reader tests.

## Experimental completion API

The [Windows IOCP driver](docs/IOCP.md) supports asynchronous datagram
submission, batch polling and replies from native receive storage.
See [matched event loops](docs/BENCHMARKS.md#windows-iocp-datagram-loops)
for the optional benchmark comparisons.

## Run the examples

After the tests, run `.\build\echo_server.exe 9000` and then
`.\build\echo_client.exe 9000` in a second terminal. The server listens on
127.0.0.1, prints its port, accepts one client within 30 seconds and exits
after echoing the stream. Omit the server port for an ephemeral port.
The client checks the bytes and prints `Echo: Hello from PIXY Net`.

For UDP, run `.\build\udp_echo.exe 127.0.0.1 3` or
`.\build\udp_echo.exe ::1 3`. The server prints its ephemeral port,
echoes three datagrams to their respective senders and exits. It times
out after ten seconds waiting for each packet.

## Use the package

In a program next to a `pixy-net` checkout, add
`import pixy_net from "../pixy-net";` and build with
`goose build path/to/program.goose --offline --cc msvc`. Adjust the
relative import to point at the directory containing `pixy_net.goose`.

See the [API](docs/API.md) for timeouts, lifetime rules and partial
results. [Benchmark notes](docs/BENCHMARKS.md) explain how to reproduce
the [resolver trials](docs/BENCHMARKS.md#windows-hostname-resolution),
the TCP comparison, [UDP trials](docs/BENCHMARKS.md#udp-loopback-comparison)
and [idle timeout distributions](docs/BENCHMARKS.md#windows-timeout-distribution).
[Project status](docs/PROJECT.md) and
[architecture](docs/ARCHITECTURE.md) track scope and remaining limitations.

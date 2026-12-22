"""Drive the same loopback server for both clients. Timing stays in the clients."""
import csv
import socket
import subprocess
import sys
from pathlib import Path
from statistics import median
from threading import Timer

BUILD = Path(__file__).resolve().parents[1] / "build"
CLIENT = BUILD / "udp_bench.exe"
SERVER = BUILD / "udp_echo.exe"
SIZES = (32, 256, 1200, 8192, 32768)
MODES = ("PIXY", "C")
WARM = 128
ROUNDS = 2000


def check_failure(mode, size, damage):
    # Corrupt an early measured echo. A timeout, crash or a later comparison
    # of just the final echo cannot satisfy the expected diagnostic.
    host = "127.0.0.1"
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as peer, \
         socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as wrong:
        peer.bind((host, 0))
        wrong.bind((host, 0))
        peer.settimeout(5)
        args = [CLIENT, mode, host, str(peer.getsockname()[1]), str(size), "2"]
        with subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
            try:
                expected = bytearray((i * 17 + 1) % 256 for i in range(size))
                for i in range(WARM + 1):
                    data, addr = peer.recvfrom(65535)
                    expected[:3] = bytes((i % WARM, 0, int(i == WARM)))
                    if data != expected:
                        raise RuntimeError(f"bad request {mode} {size} at {i}")
                    sock = peer
                    if i == WARM:
                        if damage == "payload":
                            expected[-1] ^= 1
                        else:
                            sock = wrong
                    sock.sendto(expected, addr)
                out, _ = proc.communicate(timeout=7)
                if proc.returncode != 1 or out.strip() != b"corrupt echo":
                    raise RuntimeError(f"{mode} {damage} {size} exit {proc.returncode}: {out!r}")
            finally:
                if proc.poll() is None:
                    proc.kill()


def measure(mode, host, size):
    with subprocess.Popen([SERVER, host, str(WARM + ROUNDS)],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as server:
        timer = Timer(50, server.kill)
        timer.start()
        try:
            ready = server.stdout.readline().split()
            if host == "::1" and ready[:2] == [b"SKIP", b"IPv6"]:
                if server.wait(5) or ready[2:] not in ([b"10047"], [b"10049"]):
                    raise RuntimeError(ready)
                return None
            if len(ready) != 2 or ready[0] != b"READY":
                raise RuntimeError(ready)
            args = [CLIENT, mode, host, str(int(ready[1])), str(size), str(ROUNDS)]
            result = subprocess.run(args, stdout=subprocess.PIPE, timeout=40)
            if result.returncode or not result.stdout.strip().isdigit():
                raise RuntimeError(f"{args} exit {result.returncode}: {result.stdout!r}")
            us = int(result.stdout)
            if us <= 0 or server.wait(5):
                raise RuntimeError(f"bad timing or server failure {us} {server.stdout.read()!r}")
            return us
        finally:
            timer.cancel()
            if server.poll() is None:
                server.kill()


def run(trials):
    for mode in MODES:
        for size in SIZES:
            check_failure(mode, size, "payload")
        check_failure(mode, 1200, "source")
    print("Both UDP clients rejected five damaged payloads and a wrong source port each")
    rows = []
    for family, host in ((4, "127.0.0.1"), (6, "::1")):
        for trial in range(1, trials + 1):
            for size in SIZES:
                for mode in MODES if trial % 2 else MODES[::-1]:
                    us = measure(mode, host, size)
                    if us is None:
                        if family != 6 or any(row["Family"] == 6 for row in rows):
                            raise RuntimeError("inconsistent address availability")
                        print("SKIP UDP IPv6 unavailable")
                        return rows
                    pps = 2e6 * ROUNDS / us
                    rows.append(dict(Trial=trial, Family=family, Mode=mode, Bytes=size,
                                     Rounds=ROUNDS, ElapsedUs=us, MeanRTTus=us / ROUNDS,
                                     DatagramsPerSec=round(pps, 2),
                                     PayloadMiBs=round(pps * size / 1048576, 3)))
    return rows


if __name__ == "__main__":
    results = run(int(sys.argv[1]))
    with (BUILD / "udp.csv").open("w", newline="", encoding="ascii") as output:
        writer = csv.DictWriter(output, fieldnames=results[0], lineterminator="\n")
        writer.writeheader()
        writer.writerows(results)
    print("Median trial results (both directions, payload only)")
    print("IP bytes mode RTT_us datagrams/s MiB/s")
    for key in sorted({(r["Family"], r["Bytes"], r["Mode"]) for r in results}):
        group = [r for r in results if (r["Family"], r["Bytes"], r["Mode"]) == key]
        print(*key, *(round(median(r[k] for r in group), 3)
                      for k in ("MeanRTTus", "DatagramsPerSec", "PayloadMiBs")))

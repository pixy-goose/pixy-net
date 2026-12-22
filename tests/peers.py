"""Independent loopback peers. The PowerShell runner also caps total time."""
import contextlib
from pathlib import Path
import socket
import subprocess
import sys
import time
from threading import Timer

BUILD = Path(__file__).resolve().parents[1] / "build"
HOST = "127.0.0.1"


@contextlib.contextmanager
def child(name, *args):
    # Bound even a missing READY line or a peer that makes tiny progress.
    with subprocess.Popen([BUILD / (name + ".exe"), *args],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
        timer = Timer(15, proc.kill)
        timer.start()
        try:
            yield proc
        finally:
            timer.cancel()
            if proc.poll() is None:
                proc.kill()


def read_exact(peer, size):
    data = bytearray()
    while len(data) < size:
        block = peer.recv(size - len(data))
        if not block:
            raise EOFError("short payload")
        data.extend(block)
    return data


def delayed_reader(size):
    with child("echo_server") as proc, socket.socket() as peer:
        ready = proc.stdout.readline().split()
        if len(ready) != 2 or ready[0] != b"READY":
            raise RuntimeError(ready)
        peer.settimeout(8)
        peer.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
        peer.connect((HOST, int(ready[1])))
        payload = (bytes(range(251)) * (size // 251 + 1))[:size]
        peer.sendall(payload)
        peer.shutdown(socket.SHUT_WR)
        time.sleep(0.2)
        if read_exact(peer, size) != payload or peer.recv(1) != b"":
            raise RuntimeError(f"bad echo or missing EOF at {size} bytes")
        if proc.wait(5):
            raise RuntimeError(proc.stdout.read())


def corrupt(name, target):
    # Damage exactly one non-final reply. Continue serving an unfixed client
    # through normal exit so a hang or a disconnect cannot pass this test.
    with socket.socket() as listener:
        listener.settimeout(5)
        listener.bind((HOST, 0))
        listener.listen()
        with child(name, str(listener.getsockname()[1])) as proc, listener.accept()[0] as peer:
            peer.settimeout(5)
            damaged = False
            try:
                for size, warmup, measured in [(32, 256, 5000), (65536, 16, 512)]:
                    for i in range(warmup + measured):
                        data = read_exact(peer, size)
                        if size == target and i == warmup:
                            data[-1] ^= 1
                            damaged = True
                        peer.sendall(data)
            except (EOFError, ConnectionResetError, ConnectionAbortedError):
                if not damaged:
                    raise
            code = proc.wait(5)
            output = proc.stdout.read()
            if not damaged or code != 1 or b"corrupt echo" not in output:
                raise RuntimeError(f"{name} {target} bytes, exit {code}, output {output!r}")


def udp_echo(host, family):
    payloads = (b"", bytes(range(256)), b"x", bytes(range(250)) * 240, b"a\0b")
    with child("udp_echo", host, str(len(payloads))) as proc:
        ready = proc.stdout.readline().split()
        if family == socket.AF_INET6 and ready[:2] == [b"SKIP", b"IPv6"]:
            if proc.wait(5) or ready[2:] not in ([b"10047"], [b"10049"]):
                raise RuntimeError(ready)
            print("SKIP UDP IPv6 peer", ready)
            return
        if len(ready) != 2 or ready[0] != b"READY":
            raise RuntimeError(ready)
        target = (host, int(ready[1]))
        with socket.socket(family, socket.SOCK_DGRAM) as a, socket.socket(family, socket.SOCK_DGRAM) as b:
            for peer in (a, b):
                peer.settimeout(4)
                peer.bind((host, 0))
            # Let the receiver block. Alternate source ports and check each echo.
            time.sleep(0.05)
            for i, payload in enumerate(payloads):
                peer = (a, b)[i % 2]
                if peer.sendto(payload, target) != len(payload):
                    raise RuntimeError("short UDP send")
                echo, addr = peer.recvfrom(65535)
                if addr[:2] != target or echo != payload:
                    raise RuntimeError(f"bad UDP reply {i} from {addr}")
        if proc.wait(5):
            raise RuntimeError(proc.stdout.read())
        print(host, "UDP Python peers passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["shutdown"]:
        for length in (8193, 65536, 131073, 524288):
            delayed_reader(length)
        print("delayed readers received the complete echo and EOF")
    elif sys.argv[1:] == ["udp"]:
        udp_echo(HOST, socket.AF_INET)
        udp_echo("::1", socket.AF_INET6)
    elif sys.argv[1:] == ["corruption"]:
        for mode in ("client", "direct", "baseline"):
            for length in (32, 65536):
                corrupt(mode, length)
        print("all three clients rejected corruption at both payload sizes")
    else:
        sys.exit("expected shutdown, udp or corruption")

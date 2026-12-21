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


if __name__ == "__main__":
    if sys.argv[1:] == ["shutdown"]:
        for length in (8193, 65536, 131073, 524288):
            delayed_reader(length)
        print("delayed readers received the complete echo and EOF")
    else:
        sys.exit("expected shutdown")

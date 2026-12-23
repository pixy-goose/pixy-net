import os;
import pixy_net from "..";

extern "kernel32" {
    fn GetCurrentProcess() -> u64;
    fn GetProcessHandleCount(process: u64, count: u32&) -> i32;
}

fn handles() -> u32 {
    var n: u32 = 0;
    assert(GetProcessHandleCount(GetCurrentProcess(), n) != 0);
    return n;
}

fn invalid() {
    var r = udp::Runtime {};
    let unopened, state = r.bind("127.0.0.1", 0);
    assert(state == udp::STATE && !r.valid(unopened));
    assert(r.start() == 0 && r.start() == udp::STATE);
    for host in ["", "localhost", "127.0.0.1\0extra", ":::", "[::1]", "fe80::1%12"] {
        let bad, a = r.bind(host, 0);
        let remote, b = udp::endpoint(host, 80);
        assert(a == udp::INVALID && !r.valid(bad));
        assert(b == udp::INVALID && remote.family == 0);
    }
    for port in [-1, 65536, 4294967297] {
        let bad, a = r.bind("::1", port);
        let remote, b = udp::endpoint("::1", port);
        assert(a == udp::INVALID && !r.valid(bad));
        assert(b == udp::INVALID && remote.family == 0);
    }
    let empty, e = udp::endpoint("127.0.0.1", 0);
    assert(e == udp::INVALID);
    let s, a = r.bind("127.0.0.1", 0);
    assert(a == 0 && r.live == 1);
    let count, b = r.send_to(s, empty, "", 0);
    assert(count == 0 && b == udp::INVALID);
    var buf: u8[1] = [7];
    let n, peer, c = r.receive_from(s, buf, -1);
    let m, d = r.send_to(s, empty, "a", -1);
    assert(n == 0 && c == udp::INVALID && peer.family == 0 && m == 0 && d == udp::INVALID);
    for index in [-1, 1, 4294967297] {
        let bad = udp::Socket { index, s.ticket };
        let port, err = r.local_port(bad);
        assert(port == 0 && err == udp::CLOSED && r.close(bad) == udp::CLOSED);
    }
    assert(r.close(udp::Socket {}) == udp::CLOSED && r.stop() == 0);
    assert(r.stop() == udp::STATE && !r.valid(s));
    assert(r.start() == 0 && !r.valid(s) && r.stop() == 0);
}

// Model a native bind rollback whose close failed. The owner must retain
// the handle without exposing a token, release it on stop, and allow reuse.
fn rollback() {
    var r = udp::Runtime {};
    assert(r.start() == 0);
    let previous, opened = r.bind("127.0.0.1", 0);
    assert(opened == 0 && r.close(previous) == 0);
    var raw:     u64 = 0;
    var cleanup: i32 = 0;
    var port:    i32 = 0;
    assert(pixy_native::udp_bind("127.0.0.1", 0, raw, cleanup) == 0);
    assert(pixy_native::port(raw, port) == 0 && port > 0);
    let failed, err = socket_detail::complete_open(r, udp::Socket {}, raw, false, 10022, 10055);
    assert(err == 10022 && !r.valid(failed) && r.live == 1 && r.cleanup_error() == 10055);
    let i = previous.index;
    let hidden = udp::Socket { i, r.slots[i].ticket };
    assert(!r.valid(previous) && !r.valid(hidden));
    let target, parsed = udp::endpoint("127.0.0.1", port);
    assert(parsed == 0);
    var buf: u8[1] = [42];
    let tx, a = r.send_to(hidden, target, "x", 0);
    let rx, peer, b = r.receive_from(hidden, buf, 0);
    let none, c = r.local_port(hidden);
    assert(tx == 0 && rx == 0 && peer.family == 0 && none == 0 && buf[0] == 42);
    assert(a == udp::CLOSED && b == udp::CLOSED && c == udp::CLOSED);
    assert(r.close(hidden) == udp::CLOSED && r.live == 1);

    let sibling, ok = r.bind("127.0.0.1", 0);
    assert(ok == 0 && r.live == 2);
    r.slots[i].raw = (-1) as! u64; // INVALID_SOCKET forces WSAENOTSOCK.
    assert(r.stop() == 10038 && r.live == 1 && !r.valid(sibling));
    assert(!r.valid(hidden) && r.close(hidden) == udp::CLOSED && r.cleanup_error() == 10055);
    r.slots[i].raw = raw;
    assert(r.stop() == 0 && r.live == 0 && r.cleanup_error() == 0);
    assert(r.start() == 0);
    let rebound, status = r.bind("127.0.0.1", port);
    assert(status == 0 && rebound.index == i && r.valid(rebound) && !r.valid(hidden));
    assert(r.stop() == 0);
}

fn exercise(host: const u8[:], family: i32, limit: i64) {
    var r = udp::Runtime {};
    assert(r.start() == 0);
    let receiver, a = r.bind(host, 0);
    if family == 6 && (a == 10047 || a == 10049) {
        print("SKIP UDP IPv6 unavailable ", a);
        assert(r.stop() == 0);
        return;
    }
    assert(a == 0);
    let port, b = r.local_port(receiver);
    let target, c = udp::endpoint(host, port);
    assert(b == 0 && c == 0 && port > 0);
    let duplicate, conflict = r.bind(host, port);
    assert((conflict == 10013 || conflict == 10048) && !r.valid(duplicate) && r.live == 1);

    var other = udp::Runtime {};
    assert(other.start() == 0);
    let foreign, d = other.bind(host, 0);
    assert(d == 0 && receiver.index == foreign.index && receiver.ticket != foreign.ticket);
    var buf: u8[8] = [77; 8];
    let bad, no_peer, err = other.receive_from(receiver, buf, 0);
    assert(bad == 0 && err == udp::CLOSED && no_peer.family == 0);
    let rejected, status = r.send_to(foreign, target, "x", 0);
    assert(status == udp::CLOSED && rejected == 0 && other.close(receiver) == udp::CLOSED);
    let sent, f = other.send_to(foreign, target, "alive", 1000);
    let got, sender, g = r.receive_from(receiver, buf, 1000);
    assert(f == 0 && sent == 5 && g == 0 && got == 5 && buf[..5] == "alive");
    assert(sender.family == family && sender.port > 0 && buf[5] == 77);
    assert(other.stop() == 0 && other.live == 0 && !other.valid(foreign));

    // A TCP owner can coexist and survive a UDP stop.
    var tcp_owner = tcp::Runtime {};
    assert(tcp_owner.start() == 0);
    let listener, h = tcp_owner.listen(host, 0);
    assert(h == 0 && listener.ticket != receiver.ticket);
    let tcp_port, j = tcp_owner.local_port(listener);
    assert(j == 0 && tcp_port > 0);
    let before = clock_ns();
    let none, blank, timeout = r.receive_from(receiver, buf, 25);
    assert(clock_ns() - before >= 24999000);
    assert(timeout == udp::TIMEOUT && none == 0 && blank.family == 0 && buf[..5] == "alive");

    var big: u8[65528] = [55; 65528];
    let oversized, too_big = r.send_to(receiver, target, big[..limit + 1], 1000);
    assert(oversized == 0 && too_big == udp::MESSAGE_SIZE);
    let absent, unknown, poll = r.receive_from(receiver, buf, 0);
    assert(poll == udp::WOULD_BLOCK && absent == 0 && unknown.port == 0);

    // A provider can impose a smaller limit. Probe the protocol ceiling
    // and require an intact large datagram even on such a provider.
    for size in [60000, limit] {
        big[size - 1] = 98;
        let submitted, send_err = r.send_to(receiver, target, big[..size], 2000);
        if size == limit && send_err == udp::MESSAGE_SIZE {
            assert(submitted == 0);
            print(host, " provider rejected ", size, " bytes");
        } else {
            assert(send_err == 0 && submitted == size);
            var data: u8[65528] = [0; 65528];
            let received, peer, receive_err = r.receive_from(receiver, data, 2000);
            assert(receive_err == 0 && received == size && peer.port == port);
            assert(data[..size] == big[..size] && data[size] == 0);
            print(host, " delivered ", size, " bytes");
        }
    }

    var stale = udp::Socket {};
    var warm: u32 = 0;
    for i in 100 {
        let client, k = r.bind(host, 0);
        assert(k == 0 && r.live == 2 && r.slots.len == 2 && !r.valid(stale));
        if i > 0 {
            assert(stale.index == client.index && stale.ticket != client.ticket);
            let n, closed = r.send_to(stale, target, "", 0);
            assert(n == 0 && closed == udp::CLOSED);
        }
        let local, l = r.local_port(client);
        assert(l == 0);
        big[0] = i as u8;
        let tx, t = r.send_to(client, target, big[..1024], 2147483647);
        assert(tx == 1024 && t == 0);
        var dst: u8[1024] = [0; 1024];
        let rx, peer, u = r.receive_from(receiver, dst, 2000);
        assert(rx == 1024 && u == 0 && peer.port == local && peer.ip == target.ip);
        assert(dst[..] == big[..1024]);
        let echoed, v = r.send_to(receiver, peer, dst[..1], 2000);
        let answer, origin, w = r.receive_from(client, buf, 2000);
        assert(echoed == 1 && v == 0 && answer == 1 && w == 0 && buf[0] == i);
        assert(origin.port == port && origin.family == family);
        stale = client;
        assert(r.close(client) == 0 && r.close(stale) == udp::CLOSED);
        if i == 4 { warm = handles(); }
    }
    let final_count = handles();
    assert(final_count <= warm + 8);
    assert(r.stop() == 0 && !r.valid(receiver) && r.live == 0);
    let client, k = tcp_owner.connect(host, tcp_port, 2000);
    let stream, l = tcp_owner.accept(listener, 2000);
    assert(k == 0 && l == 0);
    let tx, m = tcp_owner.send(client, "T", 2000);
    let rx, n = tcp_owner.receive(stream, buf, 2000);
    assert(m == 0 && n == 0 && tx == 1 && rx == 1 && buf[0] == 84);
    assert(tcp_owner.stop() == 0);
    print(host, " UDP 100 cycles, isolation and recovery passed, handles ", warm, " ", final_count);
}

fn main() {
    invalid();
    rollback();
    exercise("127.0.0.1", 4, 65507);
    exercise("::1", 6, 65527);
}

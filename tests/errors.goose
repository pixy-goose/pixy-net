import pixy_net from "..";
import os;

// Test-only abortive close. A peer reset must not look like orderly EOF.
extern "ws2_32" {
    fn setsockopt(s: u64, level: i32, opt: i32, value: const i32&, len: i32) -> i32;
}

fn reset_peer(host: const u8[:], optional_v6: bool) {
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    let listener, status = r.listen(host, 0);
    if optional_v6 && (status == 10047 || status == 10049) {
        print("SKIP IPv6 reset loopback unavailable ", status);
        assert(r.stop() == 0);
        return;
    }
    assert(status == 0);
    let port, local = r.local_port(listener);
    assert(local == 0 && port > 0);
    let client, a = r.connect(host, port, 2000);
    let peer, b = r.accept(listener, 2000);
    assert(a == 0 && b == 0);
    // Windows x64 LINGER { onoff=1, seconds=0 }.
    let abortive: i32 = 1;
    assert(setsockopt(r.slots[client.index].raw, 65535, 128, abortive, 4) == 0);
    assert(r.close(client) == 0);
    var dst: u8[1] = [0];
    let got, err = r.receive(peer, dst, 2000);
    assert(got == 0 && err == 10054);
    assert(r.close(peer) == 0 && !r.valid(peer) && r.live == 1);

    // Reuse the same listener after WSAECONNRESET.
    let fresh, c = r.connect(host, port, 2000);
    assert(c == 0);
    let accepted, d = r.accept(listener, 2000);
    assert(d == 0 && r.live == 3 && !r.valid(peer) && !r.valid(client));
    let sent, e = r.send_all(fresh, "x", 1000);
    assert(sent == 1 && e == 0);
    let received, f = r.receive_exact(accepted, dst, 1000);
    assert(received == 1 && f == 0 && dst == "x");
    assert(r.stop() == 0 && r.live == 0);
    print(host, " reset and recovery passed, status ", err);
}

// Supply an actual owned handle at the point where the adapter reports a
// failed close. Verify that stop frees the port without exposing the token.
fn rollback() {
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    var raw:     u64 = 0;
    var cleanup: i32 = 0;
    var port:    i32 = 0;
    assert(pixy_native::open("127.0.0.1", 0, 1, 0, raw, cleanup) == 0);
    assert(pixy_native::port(raw, port) == 0 && port > 0);
    let failed, err = tcp_detail::complete_open(r, raw, true, 10022, 10055);
    assert(!r.valid(failed) && err == 10022 && r.cleanup_error() == 10055);
    // Even the actual internal ticket must not grant access to a retained slot.
    let hidden = tcp::Socket { 0, r.slots[0].ticket };
    assert(!r.valid(hidden) && r.live == 1);
    let none, pe = r.local_port(hidden);
    let invalid, ae = r.accept(hidden, 1);
    assert(none == 0 && pe == tcp::CLOSED && !r.valid(invalid) && ae == tcp::CLOSED);
    assert(r.shutdown_write(hidden) == tcp::CLOSED && r.close(hidden) == tcp::CLOSED);
    var buf: u8[1] = [42];
    let tx, a = r.send(hidden, "x", 1);
    let full, b = r.send_all(hidden, "x", 1);
    let rx, c = r.receive(hidden, buf, 1);
    let exact, d = r.receive_exact(hidden, buf, 1);
    assert(a == tcp::CLOSED && b == tcp::CLOSED && c == tcp::CLOSED && d == tcp::CLOSED);
    assert(tx == 0 && full == 0 && rx == 0 && exact == 0 && buf[0] == 42);

    // A failed stop must close the sibling and retain only the failed slot.
    let sibling, ok = r.listen("127.0.0.1", 0);
    assert(ok == 0 && r.live == 2);
    r.slots[0].raw = (-1) as! u64; // INVALID_SOCKET forces WSAENOTSOCK.
    assert(r.stop() == 10038 && r.live == 1 && !r.valid(sibling));
    assert(!r.valid(hidden) && r.close(hidden) == tcp::CLOSED && r.cleanup_error() == 10055);
    r.slots[0].raw = raw;
    assert(r.stop() == 0 && r.live == 0 && r.cleanup_error() == 0);
    assert(r.start() == 0);
    let rebound, status = r.listen("127.0.0.1", port);
    assert(status == 0 && rebound.index == hidden.index && r.valid(rebound) && !r.valid(hidden));
    assert(r.stop() == 0);

    // Model the remaining startup reference after version rollback failed.
    assert(pixy_native::start(cleanup) == 0);
    r.rollback = 10055;
    assert(r.start() == tcp::STATE && r.stop() == 0 && r.cleanup_error() == 0);
}

fn binary_connect() {
    var r = tcp::Runtime {};
    var peer = udp::Endpoint {};
    let inactive, state = r.connect_endpoint(peer, 1000);
    assert(state == tcp::STATE && !r.valid(inactive));
    assert(r.start() == 0);
    let listener, a = r.listen("127.0.0.1", 0);
    let port, b = r.local_port(listener);
    let dest, c = udp::endpoint("127.0.0.1", port);
    assert(a == 0 && b == 0 && c == 0);
    let invalid, d = r.connect_endpoint(dest, 0);
    assert(d == tcp::INVALID && !r.valid(invalid));
    for i in 4 {
        peer = dest;
        if i == 0 { peer.family = 5; }
        if i == 1 { peer.scope = 1; }
        if i == 2 { peer.port = 0; }
        if i == 3 { peer.port = 65536; }
        let bad, e = r.connect_endpoint(peer, 1000);
        assert(e == tcp::INVALID && !r.valid(bad) && r.live == 1);
    }
    let client, f = r.connect_endpoint(dest, 1000);
    let server, g = r.accept(listener, 1000);
    assert(f == 0 && g == 0 && r.valid(client) && r.valid(server));
    assert(r.stop() == 0 && r.live == 0);
}

fn main() {
    binary_connect();
    rollback();
    reset_peer("127.0.0.1", false);
    reset_peer("::1", true);
    var r = tcp::Runtime {};
    let unopened, init_err = r.listen("127.0.0.1", 0);
    assert(init_err == tcp::STATE && !r.valid(unopened));
    assert(r.start() == 0 && r.start() == tcp::STATE);
    let host = "127.0.0.1";
    for bad in ["", "localhost", "127.0.0.999", "127.0.0.1\0extra", ":::", "fe80::1%7"] {
        let invalid, err = r.listen(bad, 0);
        assert(!r.valid(invalid) && err == tcp::INVALID);
    }
    for p in [-1, 65536] {
        let invalid, err = r.listen(host, p);
        assert(!r.valid(invalid) && err == tcp::INVALID);
    }
    let zero, z = r.connect(host, 0, 500);
    assert(!r.valid(zero) && z == tcp::INVALID);
    let no_backlog, bad_backlog = r.listen(host, 0, 0);
    assert(!r.valid(no_backlog) && bad_backlog == tcp::INVALID);
    let listener, a = r.listen(host, 0);
    assert(a == 0);
    let port, b = r.local_port(listener);
    assert(b == 0 && port > 0);
    let duplicate, conflict = r.listen(host, port);
    assert(conflict > 0 && !r.valid(duplicate) && r.live == 1);
    let before = clock_ns();
    let missing, timed = r.accept(listener, 40);
    assert(timed == tcp::TIMEOUT && !r.valid(missing));
    assert(clock_ns() - before >= 39999000);
    let client, c = r.connect(host, port, 2147483647);
    assert(c == 0);
    let peer, d = r.accept(listener, 2000);
    assert(d == 0);
    let invalid, state = r.accept(client, 50);
    assert(state == tcp::STATE && !r.valid(invalid));
    let bad_count, bad_state = r.send(listener, "x", 500);
    assert(bad_count == 0 && bad_state == tcp::STATE);
    var buf: u8[16] = [0; 16];
    let nothing, good = r.receive(peer, buf[..0], 100);
    assert(nothing == 0 && good == 0);
    let no_send, bad_time = r.send(client, "abc", 0);
    assert(no_send == 0 && bad_time == tcp::INVALID);
    let sent, ok = r.send(client, "abc", 1000);
    assert(sent == 3 && ok == 0);
    let n, partial = r.receive_exact(peer, buf, 80);
    assert(n == 3 && partial == tcp::TIMEOUT && buf[..3] == "abc");
    assert(r.shutdown_write(client) == 0);
    let late, shutdown_err = r.send(client, "late", 1000);
    assert(late == 0 && shutdown_err == 10058);
    var other = tcp::Runtime {};
    assert(other.start() == 0 && !other.valid(listener));
    // Both tables now have a live slot at the same index.
    let foreign, foreign_err = other.listen(host, 0);
    assert(foreign_err == 0 && foreign.index == listener.index);
    assert(foreign.ticket != listener.ticket && !r.valid(foreign) && !other.valid(listener));
    let other_port, other_port_err = other.local_port(foreign);
    assert(other_port_err == 0 && other_port > 0);
    let other_client, other_connect_err = other.connect(host, other_port, 2000);
    assert(other_connect_err == 0 && other.valid(other_client));
    let other_peer, other_accept_err = other.accept(foreign, 2000);
    assert(other_accept_err == 0 && other.valid(other_peer));
    assert(other.close(peer) == tcp::CLOSED && other.stop() == 0);
    assert(other.live == 0);
    assert(!other.valid(foreign) && !other.valid(other_client) && !other.valid(other_peer));
    assert(other.close(foreign) == tcp::CLOSED);
    assert(other.close(other_client) == tcp::CLOSED && other.close(other_peer) == tcp::CLOSED);

    // The original client has already shut down its write side.
    let reply_sent, reply_send_err = r.send_all(peer, "reply", 2000);
    assert(reply_sent == 5 && reply_send_err == 0);
    let reply_received, reply_receive_err = r.receive_exact(client, buf[..5], 2000);
    assert(reply_received == 5 && reply_receive_err == 0 && buf[..5] == "reply");

    let fresh_client, fresh_connect_err = r.connect(host, port, 2000);
    assert(fresh_connect_err == 0);
    let fresh_peer, fresh_accept_err = r.accept(listener, 2000);
    assert(fresh_accept_err == 0);
    let fresh_sent, fresh_send_err = r.send_all(fresh_client, "fresh", 2000);
    assert(fresh_sent == 5 && fresh_send_err == 0);
    let fresh_received, fresh_receive_err = r.receive_exact(fresh_peer, buf[..5], 2000);
    assert(fresh_received == 5 && fresh_receive_err == 0 && buf[..5] == "fresh");

    assert(r.close(client) == 0 && r.close(client) == tcp::CLOSED);
    let stale, closed = r.send(client, "x", 100);
    assert(stale == 0 && closed == tcp::CLOSED);
    assert(r.stop() == 0 && r.live == 0 && r.stop() == tcp::STATE);
    assert(r.start() == 0 && !r.valid(listener));
    let refused, error = r.connect(host, port, 5000);
    assert(!r.valid(refused) && error == 10061 && r.live == 0);
    assert(r.stop() == 0);
    print("invalid input, duplicate bind, timeout, stale handles, cleanup and refusal passed");
}

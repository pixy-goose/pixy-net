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

// Deliberately unaligned storage and nonzero guards on both sides.
struct Guarded {
    before: u8                = 71,
    peers:  dns::Endpoint[10] = [dns::Endpoint {}; 10],
    after:  u8                = 72,
}

fn validation() {
    var r = tcp::Runtime {};
    var buf = Guarded {};
    buf.peers[0].scope = 99;
    let saved = buf;
    let n, state = dns::resolve(r, "localhost", 1, buf.peers);
    assert(n == 0 && state == dns::STATE && r.start() == 0);
    for port in [-1, 0, 65536, 4294967297] {
        let count, err = dns::resolve(r, "localhost", port, buf.peers);
        assert(count == 0 && err == dns::INVALID);
    }
    for bad in ["", "localhost\0ignored"] {
        let count, err = dns::resolve(r, bad, 80, buf.peers);
        assert(count == 0 && err == dns::INVALID);
    }
    var long_name: u8[255] = [97; 255];
    let too_long, a = dns::resolve(r, long_name, 80, buf.peers);
    let wrong, b = dns::resolve(r, "localhost", 80, buf.peers, 5);
    let invalid_utf8: u8[2] = [0xc0, 0x80];
    let bad_utf8, c = dns::resolve(r, invalid_utf8, 80, buf.peers);
    assert(too_long == 0 && a == dns::INVALID && wrong == 0 && b == dns::INVALID);
    assert(bad_utf8 == 0 && c == 1113);
    let needed, d = dns::resolve(r, "localhost", 80, buf.peers[..0]);
    assert(d == dns::NO_SPACE && needed > 0 && buf == saved);
    let name = "!localhost?";
    let found, e = dns::resolve(r, name[1..10], 65535, buf.peers[1..9]);
    assert(e == dns::OK && found == needed && found <= 8);
    for peer in buf.peers[1..1 + found] {
        assert((peer.family == dns::IPV4 || peer.family == dns::IPV6) && peer.port == 65535);
    }
    assert(buf.before == 71 && buf.after == 72 && buf.peers[0] == saved.peers[0]);
    assert(buf.peers[1 + found] == saved.peers[1 + found] && buf.peers[9] == saved.peers[9]);
    assert(r.live == 0 && r.stop() == 0);
}

fn exercise(host: const u8[:], family: i32) {
    var streams = tcp::Runtime {};
    var packets = udp::Runtime {};
    assert(streams.start() == 0 && packets.start() == 0);
    let listener, a = streams.listen(host, 0);
    if family == 6 && (a == 10047 || a == 10049) {
        print("SKIP resolver IPv6 loopback unavailable ", a);
        assert(streams.stop() == 0 && packets.stop() == 0);
        return;
    }
    let port, b = streams.local_port(listener);
    let expected, c = udp::endpoint(host, port);
    assert(a == 0 && b == 0 && c == 0);
    var buf = Guarded {};
    let count, err = dns::resolve(packets, "localhost", port, buf.peers, family);
    assert(err == 0 && count > 0);
    for peer in buf.peers[..count] { assert(peer == expected); }
    let saved = buf.peers[0];
    assert(packets.stop() == 0);
    let none, stopped = dns::resolve(packets, host, port, buf.peers);
    assert(none == 0 && stopped == dns::STATE);
    // Overwrite the original storage and use the saved value with TCP.
    let total, d = dns::resolve(streams, host, 1, buf.peers[..1], family);
    assert(d == 0 && total == 1 && buf.peers[0].port == 1 && saved.port == port);
    let client, e = streams.connect_endpoint(saved, 2000);
    let server, f = streams.accept(listener, 2000);
    assert(e == 0 && f == 0);
    var dst: u8[3] = [0; 3];
    let sent, g = streams.send_all(client, "tcp", 1000);
    let got, h = streams.receive_exact(server, dst, 1000);
    assert(sent == 3 && g == 0 && got == 3 && h == 0 && dst == "tcp");

    assert(packets.start() == 0);
    let socket, i = packets.bind(host, 0);
    let local, j = packets.local_port(socket);
    assert(i == 0 && j == 0);
    let n, k = dns::resolve(streams, "localhost", local, buf.peers, family);
    assert(n > 0 && k == 0 && streams.stop() == 0);
    let tx, l = packets.send_to(socket, buf.peers[0], "udp", 1000);
    let rx, source, m = packets.receive_from(socket, dst, 1000);
    assert(tx == 3 && l == 0 && rx == 3 && m == 0 && dst == "udp" && source == buf.peers[0]);
    var warm: u32 = 0;
    for cycle in 500 {
        let size, status = dns::resolve(packets, "localhost", local, buf.peers, family);
        assert(status == 0 && size == n && source == buf.peers[0]);
        if cycle == 9 { warm = handles(); }
    }
    let final_count = handles();
    assert(final_count <= warm + 8 && packets.live == 1 && packets.stop() == 0);
    print(host, " resolved TCP and UDP, handles after 10 and 500 lookups ", warm, " ", final_count);
}

fn main() {
    validation();
    exercise("127.0.0.1", dns::IPV4);
    exercise("::1", dns::IPV6);
}

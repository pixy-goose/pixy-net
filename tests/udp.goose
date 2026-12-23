import pixy_net from "..";

fn exercise(host: const u8[:], family: i32) {
    var r = udp::Runtime {};
    assert(r.start() == 0);
    let server, a = r.bind(host, 0);
    if family == 6 && (a == 10047 || a == 10049) {
        print("SKIP UDP IPv6 unavailable ", a);
        assert(r.stop() == 0);
        return;
    }
    assert(a == 0);
    let client, b = r.bind(host, 0);
    assert(b == 0);
    let port, c = r.local_port(server);
    let local, d = r.local_port(client);
    assert(c == 0 && d == 0 && port > 0 && local > 0 && port != local);
    let target, e = udp::endpoint(host, port);
    assert(e == 0 && target.family == family);
    var buf: u8[8] = [99; 8];
    // Queue three messages. Truncation must consume only the first.
    let src = "!abcdef?";
    let sent, f = r.send_to(client, target, src[1..7], 1000);
    let empty, k = r.send_to(client, target, "", 1000);
    let last, l = r.send_to(client, target, "A\0BC", 1000);
    assert(k == 0 && empty == 0 && l == 0 && last == 4);
    assert(sent == 6 && f == 0);
    let n, peer, g = r.receive_from(server, buf[1..5], 1000);
    assert(g == udp::MESSAGE_SIZE && n == 4 && buf[1..5] == "abcd" && buf[0] == 99 && buf[5] == 99);
    assert(peer.port == local && peer.family == family && peer.ip == target.ip && peer.scope == 0);
    let zero, sender, z = r.receive_from(server, buf, 1000);
    assert(z == 0 && zero == 0 && sender.port == local && buf[1..5] == "abcd");
    let exact, source, x = r.receive_from(server, buf[1..5], 1000);
    assert(x == 0 && exact == 4 && buf[1..5] == "A\0BC");
    assert(source.port == local && buf[0] == 99 && buf[5] == 99);

    // The first saved peer still works after subsequent reads.
    let ns, h = r.send_to(server, peer, "", 0);
    assert(ns == 0 && h == 0);
    let nr, origin, j = r.receive_from(client, buf[..0], 1000);
    assert(nr == 0 && j == 0 && origin.port == port && origin.ip == target.ip);
    let one, m = r.send_to(client, target, "x", 1000);
    assert(m == 0 && one == 1);
    let discarded, who, t = r.receive_from(server, buf[..0], 1000);
    assert(discarded == 0 && t == udp::MESSAGE_SIZE && who.port == local);
    let absent, none, p = r.receive_from(server, buf, 0);
    assert(p == udp::WOULD_BLOCK && absent == 0 && none.family == 0);
    assert(r.stop() == 0);
    print(host, " UDP boundaries, peers, empty and truncated datagrams passed");
}

fn main() {
    exercise("127.0.0.1", 4);
    exercise("::1", 6);
}

import pixy_net from "pixy-goose/pixy-net@ac7be027f8298f17f922592af534d595b7023bff";

fn main() {
    var t = tcp::Runtime {};
    var u = udp::Runtime {};
    assert(t.start() == 0 && u.start() == 0);
    let socket, a = u.bind("127.0.0.1", 0);
    assert(a == 0);
    let port, b = u.local_port(socket);
    assert(b == 0 && port > 0);
    var peers: dns::Endpoint[1] = [dns::Endpoint {}; 1];
    let count, c = dns::resolve(t, "127.0.0.1", port, peers, dns::IPV4);
    assert(c == 0 && count == 1);
    assert(t.stop() == 0);
    let sent, d = u.send_to(socket, peers[0], "pixy", 2000);
    assert(d == 0 && sent == 4);
    var buf: u8[4] = [0; 4];
    let got, from_peer, e = u.receive_from(socket, buf, 2000);
    assert(e == 0 && got == 4 && buf == "pixy" && from_peer.port == port);
    assert(u.stop() == 0);
    print("external PIXY consumer passed");
}

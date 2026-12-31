import pixy_net from "..";

extern "kernel32" {
    fn GetCurrentProcess() -> u64;
    fn GetProcessHandleCount(process: u64, count: u32&) -> i32;
}

fn handles() -> u32 {
    var count: u32 = 0;
    assert(GetProcessHandleCount(GetCurrentProcess(), count) != 0);
    return count;
}

fn exercise(host: const u8[:], optional_v6: bool) {
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    let listener, a = r.listen(host, 0);
    // Only an unavailable address family or loopback permits a v6 skip.
    if optional_v6 && (a == 10047 || a == 10049) {
        print("SKIP IPv6 loopback unavailable ", a);
        assert(r.stop() == 0);
        return;
    }
    assert(a == 0);
    let port, b = r.local_port(listener);
    assert(b == 0 && port > 0);
    var old = tcp::Socket {};
    var warm: u32 = 0;
    for i in 100 {
        let client, c = r.connect(host, port, 2000);
        assert(c == 0);
        let peer, d = r.accept(listener, 2000);
        assert(d == 0 && r.live == 3);
        if i > 0 { assert(!r.valid(old) && r.close(old) == tcp::CLOSED); }
        let sent, e = r.send_all(client, "hello", 1000);
        assert(sent == 5 && e == 0);
        assert(r.shutdown_write(client) == 0);
        // Request eight bytes between guards. FIN follows the fifth byte.
        var bytes: u8[10] = [0xa5; 10];
        let got, f = r.receive_exact(peer, bytes[1..9], 1000);
        assert(got == 5 && f == tcp::EOF && bytes[1..6] == "hello");
        assert(bytes[0] == 0xa5 && bytes[9] == 0xa5);
        for untouched in bytes[6..9] { assert(untouched == 0xa5); }
        // FIN leaves the other direction open.
        let n, j = r.send_all(peer, "ok", 1000);
        assert(n == 2 && j == 0);
        assert(r.shutdown_write(peer) == 0);
        let reply, h = r.receive_exact(client, bytes[..2], 1000);
        assert(reply == 2 && h == 0 && bytes[..2] == "ok");
        let end, g = r.receive(client, bytes, 1000);
        assert(end == 0 && g == tcp::EOF);
        old = client;
        assert(r.close(client) == 0 && r.close(peer) == 0);
        assert(r.live == 1 && r.slots.len == 3);
        if i == 4 { warm = handles(); }
    }
    // Allow incidental process handles, but catch growth per connection.
    let final_count = handles();
    print(host, " process handles after 5 and 100 cycles ", warm, " ", final_count);
    assert(final_count <= warm + 8);
    assert(r.stop() == 0 && r.live == 0 && !r.valid(listener));
    print(host, " 100 cycles passed including guarded partial EOF and reverse replies");
}

fn main() {
    exercise("127.0.0.1", false);
    exercise("::1", true);
}

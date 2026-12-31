import pixy_net from "..";

fn next_event(p: iocp::Port) -> iocp::Event {
    var events: iocp::Event[1] = [iocp::Event {}; 1];
    let n, status = p.poll(events, 2000);
    assert(n == 1 && status == 0);
    events[0]
}

fn exercise(host: const u8[:], optional: bool) {
    let p, a = iocp::start(64);
    assert(a == 0);
    let server, port, b = p.bind(host);
    if optional && (b == 10047 || b == 10049) {
        print("SKIP IPv6 IOCP ", b);
        assert(p.stop(2000) == 0);
        return;
    }
    assert(b == 0 && port > 0);
    let client, local, c = p.bind(host);
    let peer, d = udp::endpoint(host, port);
    let source, e = udp::endpoint(host, local);
    assert(c == 0 && d == 0 && e == 0);
    let rx, f = p.receive(server);
    assert(f == 0 && p.discard(rx) == iocp::CLOSED);
    var events: iocp::Event[4] = [iocp::Event {}; 4];
    let none, timeout = p.poll(events, 0);
    assert(none == 0 && timeout == iocp::TIMEOUT);
    var src: u8[5] = [0, 1, 0, 255, 9];
    let tx, g = p.send_to(client, peer, src[1..4]);
    assert(g == 0);
    src[1] = 100;
    var seen = 0;
    while seen != 3 {
        let n, status = p.poll(events[1..3], 2000);
        assert(status == 0 && n >= 1 && n <= 2);
        assert(events[0].kind == 0 && events[3].kind == 0);
        for event in events[1..n + 1] {
            assert(event.status == 0 && event.count == 3);
            if event.kind == iocp::RECEIVE {
                assert(event.request == rx && event.peer == source && event.socket == server);
                assert(seen == 0 || seen == 2);
                seen += 1;
            } else {
                assert(event.kind == iocp::SEND && event.request == tx && event.socket == client);
                assert(seen < 2);
                seen += 2;
            }
        }
    }
    let response, h = p.receive(client);
    let sent, i = p.reply(rx);
    assert(h == 0 && i == 0 && sent != rx && p.discard(rx) == iocp::CLOSED);
    var dst: u8[5] = [99; 5];
    var received = false;
    for j in 2 {
        let event = next_event(p);
        assert(event.status == 0 && event.count == 3);
        if event.request == sent {
            assert(event.kind == iocp::SEND);
        } else {
            assert(!received && event.request == response && event.peer == peer);
            assert(p.take(response, dst[..2]) == iocp::FULL && dst[0] == 99);
            assert(p.take(response, dst[1..4]) == 0 && p.take(response, dst) == iocp::CLOSED);
            assert(dst[0] == 99 && dst[1] == 1 && dst[2] == 0 && dst[3] == 255 && dst[4] == 99);
            received = true;
        }
    }
    assert(received && p.stop(2000) == 0 && p.stop(0) == iocp::STATE);
    print(host, " IOCP round trip passed");
}

thread_fn other_thread(foreign: iocp::Port, socket: iocp::Socket) {
    let p, a = iocp::start();
    assert(a == 0 && foreign.stop(0) == iocp::STATE);
    let bad, b = p.receive(socket);
    assert(b == iocp::CLOSED && bad.id == 0);
    let own, port, c = p.bind("127.0.0.1");
    let rx, d = p.receive(own);
    assert(c == 0 && port > 0 && d == 0 && rx.id != 0 && p.stop(2000) == 0);
}

fn lifecycle() {
    let host = "127.0.0.1";
    let invalid, e = iocp::start(65536);
    assert(invalid.id == 0 && e == iocp::INVALID);
    let p, a = iocp::start(8);
    let extra, b = iocp::start();
    assert(a == 0 && b == iocp::STATE && extra.id == 0);
    let s, port, c = p.bind(host);
    assert(c == 0 && port > 0);
    let dup, unused, conflict = p.bind(host, port);
    assert(dup.id == 0 && unused == 0 && conflict > 0 && p.cleanup_error() == 0);
    var batch: iocp::Event[32] = [iocp::Event {}; 32];
    let empty, bad = p.poll(batch[..0], 0);
    assert(empty == 0 && bad == iocp::INVALID);
    var pending: iocp::Request[64] = [iocp::Request {}; 64];
    for &slot in pending {
        let request, status = p.receive(s);
        assert(status == 0);
        slot = request;
    }
    let full, status = p.receive(s);
    assert(status == iocp::FULL && full.id == 0);
    let count, timeout = p.poll(batch, 2);
    assert(count == 0 && timeout == iocp::TIMEOUT);
    thread_wait(thread_spawn(other_thread, p, s));
    assert(p.retire(s) == 0 && p.retire(s) == iocp::CLOSED);
    // Rebind before dequeuing the retired socket's packets.
    let fresh, local, ok = p.bind(host);
    assert(ok == 0 && local > 0 && fresh != s);
    let stale, closed = p.receive(s);
    assert(stale.id == 0 && closed == iocp::CLOSED);
    var total = 0;
    var batches = 0;
    while total < 64 {
        let n, outcome = p.poll(batch, 2000);
        assert(outcome == 0 && n >= 1 && n <= 32);
        batches += 1;
        for ev in batch[..n] {
            assert(ev.kind == iocp::RECEIVE && ev.socket == s && ev.count == 0 && ev.status == iocp::CLOSED);
            var found = false;
            for &slot in pending {
                if slot == ev.request { found = true; slot = iocp::Request {}; break; }
            }
            assert(found && p.discard(ev.request) == iocp::CLOSED);
            total += 1;
        }
    }
    assert(total == 64);
    let target, parsed = udp::endpoint(host, local);
    assert(parsed == 0);
    let rejected, size = p.send_to(fresh, target, "123456789");
    assert(rejected.id == 0 && size == 10040);
    // Queue a real empty datagram before posting its receive.
    let tx, sent = p.send_to(fresh, target, "");
    let done = next_event(p);
    assert(sent == 0 && done.request == tx && done.count == 0 && done.status == 0);
    let rx, posted = p.receive(fresh);
    let data = next_event(p);
    assert(posted == 0 && data.request == rx && data.peer == target && data.count == 0 && data.status == 0);
    assert(p.discard(rx) == 0 && p.discard(rx) == iocp::CLOSED);
    for i in 64 {
        let wait, good = p.receive(fresh);
        assert(good == 0 && wait != rx);
    }
    assert(p.stop(-1) == iocp::INVALID && p.stop(2000) == 0);
    print("IOCP drained 64 canceled operations in ", batches, " batches and stopped with 64 pending");
}

fn main() {
    lifecycle();
    exercise("127.0.0.1", false);
    exercise("::1", true);
}

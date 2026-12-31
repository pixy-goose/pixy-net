import os;
import pixy_net from "..";

extern fn io_c_batch(id: i64, socket: i64, port: i32, size: i32, depth: i32, rounds: i32, corrupt: i32, calls: i64&) -> i64;

// One window is fully drained before the next. Match request IDs and tags
// independently, since completions need not arrive in submission order.
fn batch(p: iocp::Port, s: iocp::Socket, peer: const udp::Endpoint&, tx: u8[:], rx: u8[:], depth: i64, rounds: i64, corrupt: bool) -> i64, i64 {
    var events:   iocp::Event[16]   = [iocp::Event {}; 16];
    var requests: iocp::Request[16] = [iocp::Request {}; 16];
    var calls = 0;
    assert(tx.len >= 64 && rx.len == tx.len && depth >= 1 && depth <= 8);
    let start = pixy_native::now();
    for base in rounds / depth {
        var seen: bool[8] = [false; 8];
        for &slot in requests[..depth] {
            let r, status = p.receive(s);
            assert(status == 0);
            slot = r;
        }
        tx[0] = base as! u8;
        tx[1] = (base / 256) as! u8;
        tx[2] = (rounds / 256) as u8;
        for &slot, i in requests[depth..2 * depth] {
            tx[3] = i as u8;
            let r, status = p.send_to(s, peer, tx);
            assert(status == 0);
            slot = r;
        }
        var left = 2 * depth;
        while left > 0 {
            let n, status = p.poll(events, 2000);
            assert(status == 0 && n > 0 && n <= left && n <= events.len);
            calls += 1;
            left -= n;
            for &ev in events[..n] {
                assert(ev.socket == s && ev.status == 0 && ev.count == tx.len);
                let offset = if ev.kind == iocp::RECEIVE { 0 } else { depth };
                var found = false;
                for &r in requests[offset..offset + depth] {
                    if r == ev.request { r = iocp::Request {}; found = true; break; }
                }
                assert(found && ev.request.id != 0);
                if ev.kind == iocp::SEND { continue; }
                assert(ev.kind == iocp::RECEIVE && ev.peer == peer);
                assert(p.take(ev.request, rx) == 0);
                if corrupt && base == 0 { rx[rx.len - 1] = 0; }
                let index = rx[3] as i64;
                assert(index < depth && !seen[index]);
                seen[index] = true;
                tx[3] = rx[3];
                if tx != rx { return -1, calls; }
            }
        }
    }
    return pixy_native::now() - start, calls;
}

fn main() {
    let argv = args();
    assert(argv.len == 5);
    let size, a = parse_int(argv[2]);
    let depth, b = parse_int(argv[3]);
    assert(a && b && (size == 64 || size == 1200) && (depth == 1 || depth == 8));
    let p, c = iocp::start(1200);
    let s, port, d = p.bind("127.0.0.1");
    let peer, e = udp::endpoint("127.0.0.1", port);
    assert(c == 0 && d == 0 && e == 0);
    var tx: u8[1200] = [90; 1200];
    var rx: u8[1200] = [0; 1200];
    for rounds in [256, 4096] {
        let corrupt = argv[4] == "bad" && rounds == 4096;
        var us:    i64 = 0;
        var calls: i64 = 0;
        if argv[1] == "C" {
            us = io_c_batch(p.id, s.id, peer.port, size as i32, depth as i32, rounds as i32, if corrupt { 1 } else { 0 }, calls);
        } else {
            assert(argv[1] == "PIXY");
            let elapsed, polls = batch(p, s, peer, tx[..size], rx[..size], depth, rounds, corrupt);
            us = elapsed;
            calls = polls;
        }
        if us == -1 {
            assert(p.stop(2000) == 0);
            print("corrupt payload");
            exit(1);
        }
        assert(us > 0);
        if rounds == 4096 { print(us, ",", calls); }
    }
    assert(p.stop(2000) == 0);
}

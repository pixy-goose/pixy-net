import os;
import pixy_net from "..";

extern fn c_client(host: const u8[:], port: i32, size: i32, rounds: i32, elapsed: i64&) -> i32 = "px_udp_bench";

const CORRUPT = -100;

fn batch(r: udp::Runtime&, s: udp::Socket, target: const udp::Endpoint&, tx: u8[:], rx: u8[:], count: i64, tag: u8) -> i64, i32 {
    let start = pixy_native::now();
    for i in count {
        tx[0] = i as! u8;
        tx[1] = (i / 256) as! u8;
        tx[2] = tag;
        let sent, a = r.send_to(s, target, tx, 5000);
        if a != 0 { return 0, a; }
        let got, from_peer, b = r.receive_from(s, rx, 5000);
        if b != 0 { return 0, b; }
        if sent != tx.len || got != tx.len || from_peer.port != target.port ||
            from_peer.family != target.family || from_peer.scope != target.scope ||
            from_peer.ip != target.ip || tx != rx { return 0, CORRUPT; }
    }
    return pixy_native::now() - start, 0;
}

fn pixy_client(r: udp::Runtime&, host: const u8[:], port: i64, size: i64, count: i64) -> i64, i32 {
    let s, err = r.bind(host, 0);
    if err != 0 { return 0, err; }
    let target, status = udp::endpoint(host, port);
    if status != 0 { return 0, status; }
    var tx: u8[32768] = [0; 32768];
    var rx: u8[32768] = [0; 32768];
    for i in size { tx[i] = (i * 17 + 1) as! u8; }
    let warm, check = batch(r, s, target, tx[..size], rx[..size], 128, 0);
    if check != 0 { return 0, check; }
    return batch(r, s, target, tx[..size], rx[..size], count, 1);
}

fn main() {
    let argv = args();
    assert(argv.len == 6 && (argv[2] == "127.0.0.1" || argv[2] == "::1"));
    let port, a = parse_int(argv[3]);
    let size, b = parse_int(argv[4]);
    let count, c = parse_int(argv[5]);
    assert(a && b && c && port > 0 && port <= 65535);
    assert(size >= 3 && size <= 32768 && count > 0 && count <= 65536);
    var elapsed: i64 = 0;
    var status:  i32 = 0;
    if argv[1] == "C" {
        status = c_client(argv[2], port as i32, size as i32, count as i32, elapsed);
    } else {
        assert(argv[1] == "PIXY");
        var r = udp::Runtime {};
        status = r.start();
        if status == 0 {
            let us, err = pixy_client(r, argv[2], port, size, count);
            elapsed = us;
            status = err;
            assert(r.stop() == 0);
        } else if r.cleanup_error() != 0 { assert(r.stop() == 0); }
    }
    if status == CORRUPT { print("corrupt echo"); exit(1); }
    if status != 0 { print("UDP failure ", status); exit(1); }
    print(elapsed);
}

import os;
import pixy_net from "..";

extern fn dns_prepare(family: i32, dst: dns::Endpoint[:]) -> i64;
extern fn dns_finish() -> i64;
extern fn dns_os(family: i32, rounds: i64) -> i64;
extern fn dns_c(host: const u8[:], family: i32, port: i32, expected: const dns::Endpoint[:], rounds: i64, replay: i32) -> i64;

fn pixy(r: tcp::Runtime&, family: i32, expected: const dns::Endpoint[:], rounds: i64) -> i64 {
    var dst: dns::Endpoint[16] = [dns::Endpoint {}; 16];
    let start = pixy_native::now();
    for i in rounds {
        let n, status = dns::resolve(r, "localhost", 443, dst, family);
        if status != 0 || n != expected.len || dst[..n] != expected { return -1; }
    }
    return pixy_native::now() - start;
}

fn measure(r: tcp::Runtime&, family: i32, replay: i32, trials: i64, rounds: i64) {
    var peers: dns::Endpoint[16] = [dns::Endpoint {}; 16];
    let count = dns_prepare(family, peers);
    assert(count > 0 && count <= peers.len);
    let expected = peers[..count];
    // Both loops must reject an incorrect port before timing any batches.
    peers[0].port = 80;
    assert(pixy(r, family, expected, 1) == -1);
    assert(dns_c("localhost", family, 443, expected, 1, replay) == -1);
    peers[0].port = 443;
    let methods = if replay == 1 { 2 } else { 3 };
    let warm = rounds / 10;
    for trial in trials + 1 {
        let batch = if trial == 0 { warm } else { rounds };
        for j in methods {
            let mode = (trial + j) % methods;
            var us: i64 = 0;
            if mode == 0 { us = pixy(r, family, expected, batch); }
            if mode == 1 { us = dns_c("localhost", family, 443, expected, batch, replay); }
            if mode == 2 { us = dns_os(family, batch); }
            assert(us > 0);
            if trial > 0 {
                let label = if mode == 0 { "PIXY" } else if mode == 1 { "C" } else { "Winsock" };
                let path = if replay == 1 { "Replay" } else { "Live" };
                print(path, ",", family, ",", count, ",", trial, ",", label, ",", batch, ",", us);
            }
        }
    }
    let calls = dns_finish();
    assert(calls == (replay as i64) * 2 * (1 + warm + trials * rounds));
}

fn main() {
    let argv = args();
    assert(argv.len == 3);
    let trials, ok = parse_int(argv[1]);
    let replay, valid = parse_int(argv[2]);
    assert(ok && valid && trials >= 1 && trials <= 30 && (replay == 0 || replay == 1));
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    for family in [dns::ANY, dns::IPV4, dns::IPV6] {
        let rounds = if replay == 1 { 200000 } else { 1000 };
        measure(r, family as i32, replay as i32, trials, rounds);
    }
    assert(r.stop() == 0);
}

import os;
import pixy_net from "..";

extern fn dns_prepare(family: i32, dst: dns::Endpoint[:]) -> i64;
extern fn dns_finish() -> i64;
extern fn dns_os(family: i32, rounds: i64) -> i64;
extern fn dns_load_controls() -> i32;
extern fn dns_unload_controls();
extern fn dns_control_batch(method: i32, host: const u8[:], family: i32, port: i32, expected: const dns::Endpoint[:], rounds: i64) -> i64;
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

fn run_series(r: tcp::Runtime&, family: i32, replay: i32, trials: i64, rounds: i64, supplemental: bool, expected: dns::Endpoint[:]) -> bool {
    // All materializing methods must reject an incorrect port before timing.
    expected[0].port = 80;
    if pixy(r, family, expected, 1) != -1 { return false; }
    if dns_c("localhost", family, 443, expected, 1, replay) != -1 { return false; }
    if supplemental {
        for method in 2 {
            if dns_control_batch(method as i32, "localhost", family, 443, expected, 1) != -1 { return false; }
        }
    }
    expected[0].port = 443;
    let methods = if supplemental { 5 } else if replay == 1 { 2 } else { 3 };
    let labels = ["PIXY", "C", "Winsock", "C++", "Rust"];
    let warm = rounds / 10;
    for trial in trials + 1 {
        let batch = if trial == 0 { warm } else { rounds };
        for j in methods {
            let mode = (trial + j) % methods;
            var us: i64 = 0;
            if mode == 0 { us = pixy(r, family, expected, batch); }
            if mode == 1 { us = dns_c("localhost", family, 443, expected, batch, replay); }
            if mode == 2 { us = dns_os(family, batch); }
            if mode >= 3 { us = dns_control_batch((mode - 3) as i32, "localhost", family, 443, expected, batch); }
            if us <= 0 { return false; }
            if trial > 0 {
                let label = labels[mode];
                let path = if replay == 1 { "Replay" } else { "Live" };
                print(path, ",", family, ",", expected.len, ",", trial, ",", label, ",", batch, ",", us);
            }
        }
    }
    return true;
}

fn measure(r: tcp::Runtime&, family: i32, replay: i32, trials: i64, rounds: i64, supplemental: bool) {
    var peers: dns::Endpoint[16] = [dns::Endpoint {}; 16];
    let count = dns_prepare(family, peers);
    assert(count > 0 && count <= peers.len);
    let ok = run_series(r, family, replay, trials, rounds, supplemental, peers[..count]);
    let calls = dns_finish();
    if !ok { print("Resolver benchmark failed for family ", family, " replay ", replay); }
    assert(ok && calls == (replay as i64) * 2 * (1 + rounds / 10 + trials * rounds));
}

fn main() {
    let argv = args();
    assert(argv.len == 3 || argv.len == 4);
    let trials, ok = parse_int(argv[1]);
    let replay, valid = parse_int(argv[2]);
    assert(ok && valid && trials >= 1 && trials <= 30 && (replay == 0 || replay == 1));
    let supplemental = argv.len == 4;
    if supplemental {
        assert(replay == 0 && argv[3] == "--supplemental");
        let status = dns_load_controls();
        if status != 0 { print("Could not load supplemental benchmark libraries ", status); }
        assert(status == 0);
    }
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    for family in [dns::ANY, dns::IPV4, dns::IPV6] {
        let rounds = if replay == 1 { 200000 } else { 1000 };
        measure(r, family as i32, replay as i32, trials, rounds, supplemental);
    }
    assert(r.stop() == 0);
    if supplemental { dns_unload_controls(); }
}

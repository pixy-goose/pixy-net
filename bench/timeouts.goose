import os;
import pixy_net from "..";

extern fn native_wait(s: u64, ms: i32, mode: i32) -> i32 = "px_bench_wait";

fn sample(r: udp::Runtime&, s: udp::Socket, ms: i32, mode: i32) -> i64 {
    var buf: u8[1] = [42];
    let raw = r.slots[s.index].raw;
    let start = pixy_native::now();
    if mode == 0 {
        let n, peer, status = r.receive_from(s, buf, ms);
        let elapsed = pixy_native::now() - start;
        assert(status == udp::TIMEOUT && n == 0 && peer.family == 0 && buf[0] == 42);
        assert(elapsed >= (ms as i64) * 1000);
        return elapsed;
    }
    let status = native_wait(raw, ms, mode);
    let elapsed = pixy_native::now() - start;
    assert(status == udp::TIMEOUT);
    return elapsed;
}

fn main() {
    let argv = args();
    assert(argv.len == 2);
    let count, ok = parse_int(argv[1]);
    assert(ok && count >= 1 && count <= 2000);
    var r = udp::Runtime {};
    assert(r.start() == 0);
    let s, status = r.bind("127.0.0.1", 0);
    assert(status == 0);
    print("Sample,BudgetMs,PIXYUs,selectUs,WSAPollUs");
    for ms in [1, 5] {
        // Warm up each position once. Rotate the first method every round.
        for i in count + 3 {
            var us: i64[3] = [0; 3];
            for j in 3 {
                let mode = (i + j) % 3;
                us[mode] = sample(r, s, ms as i32, mode as i32);
            }
            if i >= 3 { print(i - 2, ",", ms, ",", us[0], ",", us[1], ",", us[2]); }
        }
    }
    assert(r.stop() == 0);
}

// Windows x64 comparison. The direct declarations deliberately expose the ABI.
import os;

extern "ws2_32" {
    fn WSAStartup(version: u16, data: u64&) -> i32;
    fn socket(family: i32, kind: i32, protocol: i32) -> u64;
    fn closesocket(s: u64) -> i32;
    fn htons(x: u16) -> u16;
    fn WSACleanup() -> i32;
}

extern fn probe_start() -> i32;
extern fn probe_open() -> u64;
extern fn probe_close(s: u64) -> i32;
extern fn probe_swap(x: u16) -> u16;
extern fn probe_stop() -> i32;

fn direct_open() -> u64 { socket(2, 1, 6) }

fn measure<Swap, Open, Close>(label: const u8[:]) {
    let t0 = clock_ns();
    var sum = 0;
    for i in 2000000 { sum += Swap(i as! u16) as i64; }
    let t1 = clock_ns();
    for i in 2000 {
        let s = Open();
        assert(s != ((-1) as! u64));
        assert(Close(s) == 0);
    }
    let t2 = clock_ns();
    print(label, " ", t1 - t0, " ", t2 - t1, " ", sum);
}

fn direct() {
    var scratch = default<u64[64]>();
    assert(WSAStartup(514, scratch[0]) == 0);
    assert(htons(1) == 256);
    measure("direct", htons, direct_open, closesocket);
    assert(WSACleanup() == 0);
}

fn adapted() {
    assert(probe_start() == 0);
    assert(probe_swap(1) == 256);
    measure("adapted", probe_swap, probe_open, probe_close);
    assert(probe_stop() == 0);
}

fn main() {
    print("mode swap_ns open_close_ns checksum");
    for i in 6 {
        if i % 2 == 0 { direct(); adapted(); } else { adapted(); direct(); }
    }
}

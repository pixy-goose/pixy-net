// Experimental Windows x64 binding. Values mirror winsock2.h and ws2def.h.
// This deliberately exposes the SDK layout to test the direct DLL route.
import os;
struct Address4 { family: u16, port: u16, ip: u8[4], zero: u8[8] }

extern "ws2_32" {
    fn WSAStartup(version: u16, data: u64&) -> i32;
    fn socket(family: i32, kind: i32, protocol: i32) -> u64;
    fn htons(x: u16) -> u16;
    fn setsockopt(s: u64, level: i32, name: i32, val: const i32&, len: i32) -> i32;
    fn connect(s: u64, addr: const Address4&, len: i32) -> i32;
    fn send(s: u64, src: const u8&, len: i32, flags: i32) -> i32;
    fn recv(s: u64, dst: u8&, len: i32, flags: i32) -> i32;
    fn shutdown(s: u64, how: i32) -> i32;
    fn closesocket(s: u64) -> i32;
    fn WSACleanup() -> i32;
}

fn rounds(s: u64, tx: u8[:], rx: u8[:], count: i64) -> i64 {
    let start = clock_ns();
    for i in count {
        // Distinguish iterations and warmup from measurement.
        tx[0] = i as! u8;
        tx[1] = (i / 256) as! u8;
        tx[2] = count as! u8;
        var sent = 0;
        while sent < tx.len {
            let n = send(s, tx[sent], (tx.len - sent) as i32, 0);
            assert(n > 0);
            sent += n;
        }
        var got = 0;
        while got < rx.len {
            let n = recv(s, rx[got], (rx.len - got) as i32, 0);
            assert(n > 0);
            got += n;
        }
        if tx != rx { return -1; }
    }
    clock_ns() - start
}

fn main() {
    let argv = args();
    let port, ok = parse_int(argv[1]);
    assert(ok && port > 0 && port <= 65535);
    var scratch = default<u64[64]>();
    assert(WSAStartup(514, scratch[0]) == 0);
    let s = socket(2, 1, 6);
    assert(s != ((-1) as! u64));
    let on: i32 = 1;
    let ms: i32 = 5000;
    assert(setsockopt(s, 6, 1, on, 4) == 0);
    assert(setsockopt(s, 65535, 0x1005, ms, 4) == 0);
    assert(setsockopt(s, 65535, 0x1006, ms, 4) == 0);
    let addr = Address4 { 2, htons(port as u16), [127, 0, 0, 1], [0; 8] };
    assert(connect(s, addr, 16) == 0);
    var tx: u8[65536] = [0; 65536];
    var rx: u8[65536] = [0; 65536];
    for i in tx.len { tx[i] = (i * 17 + 1) as! u8; }
    var small = -1;
    var large = -1;
    if rounds(s, tx[..32], rx[..32], 256) >= 0 {
        small = rounds(s, tx[..32], rx[..32], 5000);
    }
    if small >= 0 && rounds(s, tx, rx, 16) >= 0 {
        large = rounds(s, tx, rx, 512);
    }
    if large < 0 {
        assert(closesocket(s) == 0 && WSACleanup() == 0);
        print("corrupt echo");
        exit(1);
    }
    assert(shutdown(s, 1) == 0 && closesocket(s) == 0 && WSACleanup() == 0);
    print(small, " ", large);
}

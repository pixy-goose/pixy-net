import pixy_net from "..";
import os;

// A persistent connection with one outstanding request at a time.
fn rounds(r: tcp::Runtime&, peer: tcp::Socket, tx: u8[:], rx: u8[:], count: i64) -> i64 {
    let start = clock_ns();
    for i in count {
        // Distinguish iterations and warmup from measurement.
        tx[0] = i as! u8;
        tx[1] = (i / 256) as! u8;
        tx[2] = count as! u8;
        let sent, a = r.send_all(peer, tx, 5000);
        assert(a == 0 && sent == tx.len);
        let got, b = r.receive_exact(peer, rx, 5000);
        assert(b == 0 && got == rx.len);
        if tx != rx { return -1; }
    }
    clock_ns() - start
}

fn main() {
    let argv = args();
    let port, ok = parse_int(argv[1]);
    assert(ok);
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    let peer, err = r.connect("127.0.0.1", port, 5000);
    assert(err == 0);
    var tx: u8[65536] = [0; 65536];
    var rx: u8[65536] = [0; 65536];
    for i in tx.len { tx[i] = (i * 17 + 1) as! u8; }
    var small = -1;
    var large = -1;
    if rounds(r, peer, tx[..32], rx[..32], 256) >= 0 {
        small = rounds(r, peer, tx[..32], rx[..32], 5000);
    }
    if small >= 0 && rounds(r, peer, tx, rx, 16) >= 0 {
        large = rounds(r, peer, tx, rx, 512);
    }
    if large < 0 {
        assert(r.stop() == 0);
        print("corrupt echo");
        exit(1);
    }
    assert(r.shutdown_write(peer) == 0);
    assert(r.stop() == 0);
    print(small, " ", large);
}

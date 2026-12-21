import pixy_net from "..";
import os;

// A persistent connection with one outstanding request at a time.
fn rounds(r: tcp::Runtime&, peer: tcp::Socket, tx: const u8[:], rx: u8[:], count: i64) -> i64 {
    let start = clock_ns();
    for i in count {
        let sent, a = r.send_all(peer, tx, 5000);
        assert(a == 0 && sent == tx.len);
        let got, b = r.receive_exact(peer, rx, 5000);
        assert(b == 0 && got == rx.len);
    }
    let elapsed = clock_ns() - start;
    assert(tx == rx);
    elapsed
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
    rounds(r, peer, tx[..32], rx[..32], 256);
    let small = rounds(r, peer, tx[..32], rx[..32], 5000);
    rounds(r, peer, tx, rx, 16);
    let large = rounds(r, peer, tx, rx, 512);
    assert(r.shutdown_write(peer) == 0);
    assert(r.stop() == 0);
    print(small, " ", large);
}

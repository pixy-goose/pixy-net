import std;
import pixy_net from "..";

const SIZE = 16777217;
const WAIT = 8000;
fn payload() -> u8[>..] {
    var data: u8[>..] = [];
    for i in SIZE { data.push((i * 73 + i / 257) as! u8); }
    return data;
}

// One thread owns each end during a full-buffer send and receive.
thread_fn producer(port: i64) {
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    let client, err = r.connect("127.0.0.1", port, WAIT);
    assert(err == 0);
    let data = payload();
    let sent, status = r.send_all(client, data, WAIT);
    assert(status == 0 && sent == SIZE);
    assert(r.shutdown_write(client) == 0);
    var ack: u8[1] = [0];
    let count, ok = r.receive_exact(client, ack, WAIT);
    assert(count == 1 && ok == 0 && ack[0] == 42);
    assert(r.stop() == 0);
}

// Drive the real transfer loop with a short-write transport. Each call
// actually submits bytes to Winsock but no more than one small fragment.
fn fragment(s: u64, src: const u8[:], until: i64, n: i32&) -> i32 {
    return pixy_native::send(s, src[..min(src.len, 4096)], until, n);
}

fn main() {
    var r = tcp::Runtime {};
    assert(r.start() == 0);
    let listener, a = r.listen("127.0.0.1", 0);
    assert(a == 0);
    let port, b = r.local_port(listener);
    assert(b == 0);
    let data = payload();
    var buf: u8[>..] = [];
    buf.resize(SIZE, 0);

    // Fragment native sends and leave the receiver idle to build backpressure.
    let client, c = r.connect("127.0.0.1", port, WAIT);
    assert(c == 0);
    let peer, d = r.accept(listener, WAIT);
    assert(d == 0);
    // Require at least three native sends, even when loopback accepts a
    // large buffer in a single call.
    let block_size = 9001;
    let written, status = tcp_detail::transfer(r, client, data[..block_size], WAIT, true, fragment);
    assert(written == block_size && status == 0);
    let total, success = r.receive_exact(peer, buf[..block_size], WAIT);
    assert(total == block_size && success == 0 && buf[..total] == data[..total]);
    let sent, e = tcp_detail::transfer(r, client, data[..], 150, true, fragment);
    assert(sent > 0 && sent < SIZE && e == tcp::TIMEOUT);
    let read, f = r.receive_exact(peer, buf[..sent], WAIT);
    assert(f == 0 && read == sent && buf[..read] == data[..sent]);
    // Continue from the acknowledged prefix, without duplicating bytes.
    let next, g = r.send(client, data[sent..sent + 1], WAIT);
    assert(next == 1 && g == 0);
    let one, h = r.receive(peer, buf[sent..], WAIT);
    assert(one == 1 && h == 0 && buf[sent] == data[sent]);
    assert(r.close(client) == 0 && r.close(peer) == 0);
    print("partial send before timeout ", sent, " bytes, resumed correctly");

    let worker = thread_spawn(producer, port);
    let incoming, j = r.accept(listener, WAIT);
    assert(j == 0);
    let got, k = r.receive_exact(incoming, buf, WAIT);
    assert(got == SIZE && k == 0 && buf[..] == data[..]);
    let reply, l = r.send_all(incoming, "*", WAIT);
    assert(l == 0 && reply == 1);
    assert(thread_wait(worker));
    assert(r.stop() == 0);
    print("large binary transfer passed ", got);
}

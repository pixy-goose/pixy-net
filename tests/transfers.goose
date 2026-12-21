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

// Force multiple short calls and a precise failure point on a real stream.
// Preserve the deadline even when the kernel accepts every submitted byte.
var expected_deadline = 0;
fn short_write(s: u64, src: const u8[:], until: i64, n: i32&) -> i32 {
    if src.len == 9 { expected_deadline = until; }
    assert(until == expected_deadline && src.len >= 4);
    if src.len == 4 { return tcp::TIMEOUT; }
    return pixy_native::send(s, src[..min(2, src.len - 4)], until, n);
}

fn short_read(s: u64, dst: u8[:], until: i64, n: i32&) -> i32 {
    if dst.len == 9 { expected_deadline = until; }
    assert(until == expected_deadline && dst.len >= 6);
    if dst.len == 6 { return tcp::TIMEOUT; }
    return pixy_native::receive(s, dst[..1], until, n);
}

fn interrupted(r: tcp::Runtime&, client: tcp::Socket, peer: tcp::Socket) {
    let src = "123456789";
    var dst: u8[9] = [0; 9];
    let sent, a = tcp_detail::transfer(r, client, src[..], WAIT, true, short_write);
    assert(sent == 5 && a == tcp::TIMEOUT);
    let read, b = tcp_detail::transfer(r, peer, dst[..], WAIT, true, short_read);
    assert(read == 3 && b == tcp::TIMEOUT && dst[..read] == src[..read]);
    assert(dst[read] == 0);
    let tail, c = r.send_all(client, src[sent..], WAIT);
    let rest, d = r.receive_exact(peer, dst[read..], WAIT);
    assert(tail == 4 && rest == 6 && c == 0 && d == 0 && dst[..] == src);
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
    interrupted(r, client, peer);
    // Require at least three native sends, even when loopback accepts a
    // large buffer in a single call.
    let block_size = 9001;
    let written, status = tcp_detail::transfer(r, client, data[..block_size], WAIT, true, fragment);
    assert(written == block_size && status == 0);
    let total, success = r.receive_exact(peer, buf[..block_size], WAIT);
    assert(total == block_size && success == 0 && buf[..total] == data[..total]);
    let sent, e = tcp_detail::transfer(r, client, data[..], 150, true, fragment);
    // Kernel buffering and scheduling determine the prefix in this case.
    assert((sent < SIZE && e == tcp::TIMEOUT) || (sent == SIZE && e == 0));
    let read, f = r.receive_exact(peer, buf[..sent], WAIT);
    assert(f == 0 && read == sent && buf[..read] == data[..sent]);
    var offset = sent;
    while offset < SIZE {
        let end = min(SIZE, offset + 8192);
        let next, g = r.send_all(client, data[offset..end], WAIT);
        assert(next == end - offset && g == 0);
        let tail, h = r.receive_exact(peer, buf[offset..end], WAIT);
        assert(tail == next && h == 0);
        offset = end;
    }
    assert(buf[..] == data[..] && r.shutdown_write(client) == 0);
    let extra, eof = r.receive(peer, buf[..1], WAIT);
    assert(extra == 0 && eof == tcp::EOF);
    assert(r.close(client) == 0 && r.close(peer) == 0);
    print("verified interrupted transfers and full stream, initial write ", sent);

    let worker = thread_spawn(producer, port);
    let incoming, j = r.accept(listener, WAIT);
    assert(j == 0);
    // Do not let data from the first test mask missing writes.
    for i in SIZE { buf[i] = 0; }
    let got, k = r.receive_exact(incoming, buf, WAIT);
    assert(got == SIZE && k == 0 && buf[..] == data[..]);
    let leftover, end_status = r.receive(incoming, buf[..1], WAIT);
    assert(leftover == 0 && end_status == tcp::EOF);
    let reply, l = r.send_all(incoming, "*", WAIT);
    assert(l == 0 && reply == 1);
    assert(thread_wait(worker));
    assert(r.stop() == 0);
    print("large binary transfer passed ", got);
}

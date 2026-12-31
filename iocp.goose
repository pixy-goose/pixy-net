// Experimental Windows datagram completions. Tokens never contain pointers.
import udp;
namespace iocp;

const OK = 0;
const INVALID = -1;
const TIMEOUT = -2;
const CLOSED = -4;
const STATE = -5;
const SHORT_SEND = -6;
const FULL = -7;
const RECEIVE = 1;
const SEND = 2;

struct Port { id: i64 = 0 }
struct Socket { id: i64 = 0 }
struct Request { id: i64 = 0 }

struct Event {
    request: Request       = Request {},
    socket:  Socket        = Socket {},
    kind:    i32           = 0,
    count:   i32           = 0,
    status:  i32           = 0,
    peer:    udp::Endpoint = udp::Endpoint {},
}

extern fn px_io_start(capacity: i32, id: i64&) -> i32;
extern fn px_io_stop(id: i64, ms: i32) -> i32;
extern fn px_io_cleanup(id: i64) -> i32;
extern fn px_io_bind(id: i64, host: const u8[:], port: i32, socket: i64&, bound: i32&) -> i32;
extern fn px_io_retire(id: i64, socket: i64) -> i32;
extern fn px_io_receive(id: i64, socket: i64, token: i64&) -> i32;
extern fn px_io_send(id: i64, socket: i64, ip: const u8[:], family: i32, port: i32, scope: u32, src: const u8[:], token: i64&) -> i32;
extern fn px_io_reply(id: i64, received: i64, token: i64&) -> i32;
extern fn px_io_take(id: i64, received: i64, dst: u8[:], discard: i32) -> i32;
extern fn px_io_poll(id: i64, dst: Event[:], ms: i32, count: i32&) -> i32;

fn start(capacity: i32 = 2048) -> Port, i32 {
    var p = Port {};
    let err = px_io_start(capacity, p.id);
    return p, err;
}
fn stop(p: Port, ms: i32) -> i32 { px_io_stop(p.id, ms) }
fn cleanup_error(p: Port) -> i32 { px_io_cleanup(p.id) }
fn bind(p: Port, host: const u8[:], port: i64 = 0) -> Socket, i64, i32 {
    if port < 0 || port > 65535 { return Socket {}, 0, INVALID; }
    var s = Socket {};
    var bound: i32 = 0;
    let err = px_io_bind(p.id, host, port as i32, s.id, bound);
    return s, bound, err;
}
fn retire(p: Port, s: Socket) -> i32 { px_io_retire(p.id, s.id) }

fn receive(p: Port, s: Socket) -> Request, i32 {
    var r = Request {};
    let err = px_io_receive(p.id, s.id, r.id);
    return r, err;
}
fn send_to(p: Port, s: Socket, peer: const udp::Endpoint&, src: const u8[:]) -> Request, i32 {
    var r = Request {};
    let err = px_io_send(p.id, s.id, peer.ip, peer.family, peer.port, peer.scope, src, r.id);
    return r, err;
}
fn poll(p: Port, dst: Event[:], ms: i32) -> i64, i32 {
    var n: i32 = 0;
    let err = px_io_poll(p.id, dst, ms, n);
    return n, err;
}

// A successful receive must be consumed once. A failed attempt can retry.
fn take(p: Port, r: Request, dst: u8[:]) -> i32 { px_io_take(p.id, r.id, dst, 0) }
fn discard(p: Port, r: Request) -> i32 {
    var empty: u8[1] = [0];
    px_io_take(p.id, r.id, empty[..0], 1)
}
fn reply(p: Port, received: Request) -> Request, i32 {
    var sent = Request {};
    let err = px_io_reply(p.id, received.id, sent.id);
    return sent, err;
}

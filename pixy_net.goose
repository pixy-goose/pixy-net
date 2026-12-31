import native.owner;
import udp;
import dns;
import iocp;
namespace tcp;

// Positive errors are native codes. No hidden exceptions or global last error.
const OK = 0;
const INVALID = -1;
const TIMEOUT = -2;
const EOF = -3;
const CLOSED = -4;
const STATE = -5;

struct Socket { index: i64 = 0, ticket: i64 = 0 }

type Slot = socket_detail::Slot;

// Each owner keeps one table. Its capacity follows peak concurrent sockets.
root struct Runtime {
    slots:    Slot[>..] = [],
    free:     i64       = -1,
    rollback: i32       = 0,
    active:   bool      = false,
    live:     i64       = 0,
}

fn start(r: Runtime&) -> i32 { socket_detail::start(r) }
fn cleanup_error(r: Runtime&) -> i32 { r.rollback }
fn valid(r: Runtime&, s: Socket) -> bool { socket_detail::valid(r, s) }
fn close(r: Runtime&, s: Socket) -> i32 { socket_detail::close(r, s) }
fn stop(r: Runtime&) -> i32 { socket_detail::stop(r) }

fn tcp_detail::complete_open(r: tcp::Runtime&, raw: u64, listener: bool, err: i32, cleanup: i32) -> tcp::Socket, i32 {
    return socket_detail::complete_open(r, tcp::Socket {}, raw, listener, err, cleanup);
}

fn listen(r: Runtime&, host: const u8[:], port: i64, backlog: i32 = 128) -> Socket, i32 {
    if !r.active { return Socket {}, STATE; }
    if port < 0 || port > 65535 || backlog < 1 { return Socket {}, INVALID; }
    var raw:     u64 = 0;
    var cleanup: i32 = OK;
    let err = pixy_native::open(host, port as i32, backlog, 0, raw, cleanup);
    return tcp_detail::complete_open(r, raw, true, err, cleanup);
}

fn connect(r: Runtime&, host: const u8[:], port: i64, timeout_ms: i32) -> Socket, i32 {
    if !r.active { return Socket {}, STATE; }
    if port < 1 || port > 65535 || timeout_ms <= 0 { return Socket {}, INVALID; }
    var raw:     u64 = 0;
    var cleanup: i32 = OK;
    let err = pixy_native::open(host, port as i32, 0, socket_detail::deadline(timeout_ms), raw, cleanup);
    return tcp_detail::complete_open(r, raw, false, err, cleanup);
}

fn connect_endpoint(r: Runtime&, peer: const udp::Endpoint&, timeout_ms: i32) -> Socket, i32 {
    if !r.active { return Socket {}, STATE; }
    if timeout_ms <= 0 { return Socket {}, INVALID; }
    var raw:     u64 = 0;
    var cleanup: i32 = OK;
    let err = pixy_native::connect_endpoint(peer.ip, peer.family, peer.port, peer.scope, timeout_ms, raw, cleanup);
    return tcp_detail::complete_open(r, raw, false, err, cleanup);
}

fn local_port(r: Runtime&, s: Socket) -> i64, i32 {
    return socket_detail::local_port(r, s);
}

fn accept(r: Runtime&, s: Socket, timeout_ms: i32) -> Socket, i32 {
    if !valid(r, s) { return Socket {}, CLOSED; }
    if !r.slots[s.index].listener { return Socket {}, STATE; }
    if timeout_ms <= 0 { return Socket {}, INVALID; }
    var raw:     u64 = 0;
    var cleanup: i32 = OK;
    let err = pixy_native::accept(r.slots[s.index].raw, socket_detail::deadline(timeout_ms), raw, cleanup);
    return tcp_detail::complete_open(r, raw, false, err, cleanup);
}

fn shutdown_write(r: Runtime&, s: Socket) -> i32 {
    if !valid(r, s) { return CLOSED; }
    if r.slots[s.index].listener { return STATE; }
    pixy_native::finish(r.slots[s.index].raw)
}

// Op is specialized at compile time. The full transfer shares a single deadline.
fn tcp_detail::transfer<Op>(r: tcp::Runtime&, s: tcp::Socket, buf, timeout_ms: i32, full: bool) -> i64, i32 {
    if !tcp::valid(r, s) { return 0, tcp::CLOSED; }
    if r.slots[s.index].listener { return 0, tcp::STATE; }
    if timeout_ms <= 0 { return 0, tcp::INVALID; }
    let deadline = socket_detail::deadline(timeout_ms);
    var done = 0;
    while done < buf.len {
        var n: i32 = 0;
        let err = Op(r.slots[s.index].raw, buf[done..], deadline, n);
        if err != tcp::OK { return done, err; }
        done += n;
        if !full { break; }
    }
    return done, tcp::OK;
}

fn send(r: Runtime&, s: Socket, buf: const u8[:], timeout_ms: i32) -> i64, i32 {
    return tcp_detail::transfer(r, s, buf, timeout_ms, false, pixy_native::send);
}
fn send_all(r: Runtime&, s: Socket, buf: const u8[:], timeout_ms: i32) -> i64, i32 {
    return tcp_detail::transfer(r, s, buf, timeout_ms, true, pixy_native::send);
}
fn receive(r: Runtime&, s: Socket, buf: u8[:], timeout_ms: i32) -> i64, i32 {
    return tcp_detail::transfer(r, s, buf, timeout_ms, false, pixy_native::receive);
}
fn receive_exact(r: Runtime&, s: Socket, buf: u8[:], timeout_ms: i32) -> i64, i32 {
    return tcp_detail::transfer(r, s, buf, timeout_ms, true, pixy_native::receive);
}

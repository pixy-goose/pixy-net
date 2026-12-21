import native.abi;
namespace tcp;

// Positive errors are native codes. No hidden exceptions or global last error.
const OK = 0;
const INVALID = -1;
const TIMEOUT = -2;
const EOF = -3;
const CLOSED = -4;
const STATE = -5;

struct Socket { index: i64 = 0, ticket: i64 = 0 }

struct Slot { raw: u64, ticket: i64, listener: bool, next: i64 }

// Each owner keeps one table. Its capacity follows peak concurrent sockets.
root struct Runtime {
    slots:    Slot[>..] = [],
    free:     i64       = -1,
    rollback: i32       = 0,
    active:   bool      = false,
    live:     i64       = 0,
}

fn start(r: Runtime&) -> i32 {
    if r.active || r.rollback != OK { return STATE; }
    let err = pixy_native::start(r.rollback);
    r.active = err == OK;
    err
}

// First secondary failure since start. Cleared by successful stop.
fn cleanup_error(r: Runtime&) -> i32 { r.rollback }

fn valid(r: Runtime&, s: Socket) -> bool {
    r.active && s.ticket != 0 && s.index >= 0 && s.index < r.slots.len &&
        r.slots[s.index].ticket == s.ticket
}

fn close(r: Runtime&, s: Socket) -> i32 {
    if !valid(r, s) { return CLOSED; }
    let slot .= r.slots[s.index];
    let err = pixy_native::close(slot.raw);
    if err != OK { return err; }
    slot.ticket = 0;
    slot.next = r.free;
    r.free = s.index;
    r.live--;
    OK
}

// Try all remaining sockets. Keep the runtime active if cleanup needs a retry.
fn stop(r: Runtime&) -> i32 {
    // Even a failed version negotiation may still own a startup reference.
    if !r.active && r.rollback == OK { return STATE; }
    var first: i32 = OK;
    for i in r.slots.len {
        let ticket = r.slots[i].ticket;
        if ticket != 0 {
            let err = close(r, Socket { i, ticket });
            if first == OK { first = err; }
        }
    }
    if first != OK { return first; }
    let err = pixy_native::stop();
    if err == OK { r.active = false; r.rollback = OK; }
    err
}

fn tcp_detail::adopt(r: tcp::Runtime&, raw: u64, listener: bool) -> tcp::Socket {
    let slot = tcp::Slot { raw, pixy_native::ticket(), listener, -1 };
    var i = r.free;
    if i < 0 {
        i = r.slots.len;
        r.slots.push(slot);
    } else {
        r.free = r.slots[i].next;
        r.slots[i] = slot;
    }
    r.live++;
    tcp::Socket { i, slot.ticket }
}

fn tcp_detail::complete_open(r: tcp::Runtime&, raw: u64, listener: bool, err: i32, cleanup: i32) -> tcp::Socket, i32 {
    if err == tcp::OK { return tcp_detail::adopt(r, raw, listener), tcp::OK; }
    if cleanup != tcp::OK {
        if r.rollback == tcp::OK { r.rollback = cleanup; }
        // Only stop() sees this slot. Never expose a failed socket.
        tcp_detail::adopt(r, raw, listener);
    }
    return tcp::Socket {}, err;
}

fn tcp_detail::deadline(timeout_ms: i32) -> i64 {
    pixy_native::now() + (timeout_ms as i64) * 1000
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
    let err = pixy_native::open(host, port as i32, 0, tcp_detail::deadline(timeout_ms), raw, cleanup);
    return tcp_detail::complete_open(r, raw, false, err, cleanup);
}

fn local_port(r: Runtime&, s: Socket) -> i64, i32 {
    if !valid(r, s) { return 0, CLOSED; }
    var port: i32 = 0;
    let err = pixy_native::port(r.slots[s.index].raw, port);
    return port, err;
}

fn accept(r: Runtime&, s: Socket, timeout_ms: i32) -> Socket, i32 {
    if !valid(r, s) { return Socket {}, CLOSED; }
    if !r.slots[s.index].listener { return Socket {}, STATE; }
    if timeout_ms <= 0 { return Socket {}, INVALID; }
    var raw:     u64 = 0;
    var cleanup: i32 = OK;
    let err = pixy_native::accept(r.slots[s.index].raw, tcp_detail::deadline(timeout_ms), raw, cleanup);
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
    let deadline = tcp_detail::deadline(timeout_ms);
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

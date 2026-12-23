import native.abi;
namespace socket_detail;

// Specialized for each protocol's root owner and token type.
const OK = 0;
const CLOSED = -4;
const STATE = -5;

// A free slot has ticket zero and uses next as its free-list link.
// Owned slots keep a nonzero ticket for stop(). Their unused link holds
// either -1 (public) or CLEANUP_ONLY, outside the free-list index range.
const CLEANUP_ONLY = -2;

struct Slot { raw: u64, ticket: i64, listener: bool, next: i64 }

fn start<R>(r: R&) -> i32 {
    if r.active || r.rollback != OK { return STATE; }
    let err = pixy_native::start(r.rollback);
    r.active = err == OK;
    err
}

fn valid<R, S>(r: R&, s: S) -> bool {
    r.active && s.ticket != 0 && s.index >= 0 && s.index < r.slots.len &&
        r.slots[s.index].ticket == s.ticket && r.slots[s.index].next != CLEANUP_ONLY
}

fn release<R>(r: R&, index: i64) -> i32 {
    let slot .= r.slots[index];
    let err = pixy_native::close(slot.raw);
    if err != OK { return err; }
    slot.ticket = 0;
    slot.next = r.free;
    r.free = index;
    r.live--;
    OK
}

fn close<R, S>(r: R&, s: S) -> i32 {
    if !valid(r, s) { return CLOSED; }
    release(r, s.index)
}

// Keep failed closes live for retry, including sockets retained by rollback.
fn stop<R>(r: R&) -> i32 {
    if !r.active && r.rollback == OK { return STATE; }
    var first: i32 = OK;
    for i in r.slots.len {
        if r.slots[i].ticket != 0 {
            let err = release(r, i);
            if first == OK { first = err; }
        }
    }
    if first != OK { return first; }
    let err = pixy_native::stop();
    if err == OK { r.active = false; r.rollback = OK; }
    err
}

fn complete_open<R, S>(r: R&, empty: S, raw: u64, listener: bool, err: i32, cleanup: i32) -> S, i32 {
    if err != OK {
        if cleanup == OK { return empty, err; }
        if r.rollback == OK { r.rollback = cleanup; }
    }
    var slot = Slot { raw, pixy_native::ticket(), listener, -1 };
    if err != OK { slot.next = CLEANUP_ONLY; }
    var i = r.free;
    if i < 0 {
        i = r.slots.len;
        r.slots.push(slot);
    } else {
        r.free = r.slots[i].next;
        r.slots[i] = slot;
    }
    r.live++;
    if err != OK { return empty, err; }
    var token = empty;
    token.index = i;
    token.ticket = slot.ticket;
    return token, OK;
}

fn local_port<R, S>(r: R&, s: S) -> i64, i32 {
    if !valid(r, s) { return 0, CLOSED; }
    var port: i32 = 0;
    let err = pixy_native::port(r.slots[s.index].raw, port);
    return port, err;
}

fn deadline(timeout_ms: i32) -> i64 {
    pixy_native::now() + (timeout_ms as i64) * 1000
}

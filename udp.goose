import native.owner;
namespace udp;

const OK = 0;
const INVALID = -1;
const TIMEOUT = -2;
const CLOSED = -4;
const STATE = -5;
const SHORT_SEND = -6;
const WOULD_BLOCK = 10035;
const MESSAGE_SIZE = 10040;

struct Socket { index: i64 = 0, ticket: i64 = 0 }

root struct Runtime {
    slots:    socket_detail::Slot[>..] = [],
    free:     i64                      = -1,
    rollback: i32                      = 0,
    active:   bool                     = false,
    live:     i64                      = 0,
}

// Network-order octets. IPv4 uses the first four bytes. No pointer to
// native memory survives the call, so a peer can be saved for later replies.
struct Endpoint {
    ip:     u8[16] = [0; 16],
    family: i32    = 0,
    port:   i32    = 0,
    scope:  u32    = 0,
}

fn endpoint(host: const u8[:], port: i64) -> Endpoint, i32 {
    if port < 1 || port > 65535 { return Endpoint {}, INVALID; }
    var peer = Endpoint {};
    let err = pixy_native::udp_endpoint(host, peer.ip, peer.family);
    if err == OK { peer.port = port as i32; }
    return peer, err;
}

fn start(r: Runtime&) -> i32 { socket_detail::start(r) }
fn cleanup_error(r: Runtime&) -> i32 { r.rollback }
fn valid(r: Runtime&, s: Socket) -> bool { socket_detail::valid(r, s) }
fn close(r: Runtime&, s: Socket) -> i32 { socket_detail::close(r, s) }
fn stop(r: Runtime&) -> i32 { socket_detail::stop(r) }

fn local_port(r: Runtime&, s: Socket) -> i64, i32 {
    return socket_detail::local_port(r, s);
}

fn bind(r: Runtime&, host: const u8[:], port: i64) -> Socket, i32 {
    if !r.active { return Socket {}, STATE; }
    if port < 0 || port > 65535 { return Socket {}, INVALID; }
    var raw:     u64 = 0;
    var cleanup: i32 = OK;
    let err = pixy_native::udp_bind(host, port as i32, raw, cleanup);
    return socket_detail::complete_open(r, Socket {}, raw, false, err, cleanup);
}

fn udp_detail::deadline(ms: i32) -> i64 {
    if ms == 0 { return 0; }
    socket_detail::deadline(ms)
}

fn send_to(r: Runtime&, s: Socket, peer: const Endpoint&, src: const u8[:], ms: i32) -> i64, i32 {
    if !valid(r, s) { return 0, CLOSED; }
    if ms < 0 { return 0, INVALID; }
    var n: i32 = 0;
    let err = pixy_native::udp_send(r.slots[s.index].raw, peer.ip, peer.family, peer.port, peer.scope, src, udp_detail::deadline(ms), n);
    return n, err;
}

fn receive_from(r: Runtime&, s: Socket, dst: u8[:], ms: i32) -> i64, Endpoint, i32 {
    if !valid(r, s) { return 0, Endpoint {}, CLOSED; }
    if ms < 0 { return 0, Endpoint {}, INVALID; }
    var n: i32 = 0;
    var peer = Endpoint {};
    let err = pixy_native::udp_receive(r.slots[s.index].raw, dst, udp_detail::deadline(ms), n, peer.ip, peer.family, peer.port, peer.scope);
    return n, peer, err;
}

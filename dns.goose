import udp;
namespace dns;

const ANY = 0;
const IPV4 = 4;
const IPV6 = 6;

const OK = 0;
const INVALID = -1;
const STATE = -5;
const NO_SPACE = -7;
const NO_ADDRESS = -8;
const BAD_RESULT = -9;

type Endpoint = udp::Endpoint;

extern fn pixy_native::resolve(host: const u8[:], port: i32, family: i32, dst: dns::Endpoint[:], count: i64&) -> i32 = "px_resolve";

// One blocking call borrows the runtime's Winsock reference and the output
// slice. NO_SPACE reports the required length without publishing a prefix.
fn dns_detail::lookup(active: bool, host: const u8[:], port: i64, dst: dns::Endpoint[:], family: i32) -> i64, i32 {
    if !active { return 0, dns::STATE; }
    if port < 1 || port > 65535 { return 0, dns::INVALID; }
    var count: i64 = 0;
    let err = pixy_native::resolve(host, port as i32, family, dst, count);
    return count, err;
}

fn resolve(r: tcp::Runtime&, host: const u8[:], port: i64, dst: Endpoint[:], family: i32 = ANY) -> i64, i32 {
    return dns_detail::lookup(r.active, host, port, dst, family);
}

fn resolve(r: udp::Runtime&, host: const u8[:], port: i64, dst: Endpoint[:], family: i32 = ANY) -> i64, i32 {
    return dns_detail::lookup(r.active, host, port, dst, family);
}

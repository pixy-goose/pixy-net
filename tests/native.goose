// This executable links an instrumented copy of the adapter in isolation.
extern fn native_checks() -> i32;
extern fn dns_checks() -> i32;
extern fn dns_bench_checks() -> i32;
extern fn check_slice(src: const u8[:], dst: u8[:], count: i32&, token: u64&) -> i32;

fn main() {
    var buf:   u8[6] = [9; 6];
    var count: i32   = -1;
    var token: u64   = 0;
    let src = "!test?";
    assert(check_slice(src[1..5], buf[1..5], count, token) == -1234);
    assert(count == 4 && token == 0x1234567887654321);
    assert(buf[0] == 9 && buf[5] == 9 && buf[1..5] == "test");
    let line = native_checks();
    if line != 0 { print("native_checks.c failure at line ", line); }
    assert(line == 0);
    let fault = dns_checks();
    if fault != 0 { print("dns_checks.c failure at line ", fault); }
    assert(fault == 0);
    let benchmark = dns_bench_checks();
    if benchmark != 0 { print("dns_bench_checks.c failure at line ", benchmark); }
    assert(benchmark == 0);
    print("native clock, deadline, resolver, benchmark cleanup and ABI checks passed");
}

extern fn iocp_checks() -> i32;

fn main() {
    let line = iocp_checks();
    if line != 0 { print("IOCP fault test failed on line ", line); }
    assert(line == 0);
    print("IOCP fault, truncation and protected-page checks passed");
}

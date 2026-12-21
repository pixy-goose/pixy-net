// Only argument parsing and output use Goose. Both timers are inside C.
import os;
extern fn baseline(port: i32, small: i64&, large: i64&) -> i32 = "px_baseline";

fn main() {
    let argv = args();
    let port, ok = parse_int(argv[1]);
    assert(ok && port > 0 && port <= 65535);
    var small: i64 = 0;
    var large: i64 = 0;
    let status = baseline(port as i32, small, large);
    if status == -100 { print("corrupt echo"); exit(1); }
    if status != 0 { print("native failure ", status); exit(1); }
    print(small, " ", large);
}

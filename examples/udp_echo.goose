import pixy_net from "..";
import os;

// Loopback only. Reply once to the actual sender of each packet.
fn serve(r: udp::Runtime&, host: const u8[:], count: i64) -> i32 {
    let s, err = r.bind(host, 0);
    if host == "::1" && (err == 10047 || err == 10049) {
        print("SKIP IPv6 ", err);
        return 0;
    }
    if err != 0 { return err; }
    let port, status = r.local_port(s);
    if status != 0 { return status; }
    print("READY ", port);
    flush_stdout();
    var buf: u8[65535] = [0; 65535];
    for i in count {
        let n, peer, read_err = r.receive_from(s, buf, 10000);
        if read_err != 0 { return read_err; }
        let sent, write_err = r.send_to(s, peer, buf[..n], 10000);
        if write_err != 0 { return write_err; }
        if sent != n { return udp::SHORT_SEND; }
    }
    return 0;
}

fn main() {
    let argv = args();
    if argv.len != 3 || (argv[1] != "127.0.0.1" && argv[1] != "::1") { exit(2); }
    let count, ok = parse_int(argv[2]);
    if !ok || count < 1 { exit(2); }
    var r = udp::Runtime {};
    let startup = r.start();
    if startup != 0 {
        print("startup error ", startup);
        if r.cleanup_error() != 0 {
            print("rollback error ", r.cleanup_error(), " retry ", r.stop());
        }
        exit(1);
    }
    let result = serve(r, argv[1], count);
    let rollback = r.cleanup_error();
    let cleanup = r.stop();
    if result != 0 || cleanup != 0 {
        print("server error ", result, " rollback ", rollback, " cleanup ", cleanup);
        exit(1);
    }
}

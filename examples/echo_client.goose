import pixy_net from "..";
import os;

fn exchange(r: tcp::Runtime&, port: i64) -> i32 {
    let peer, err = r.connect("127.0.0.1", port, 3000);
    if err != 0 { return err; }
    let message = "Hello from PIXY Net";
    let sent, write_err = r.send_all(peer, message, 3000);
    if write_err != 0 { return write_err; }
    let shutdown_err = r.shutdown_write(peer);
    if shutdown_err != 0 { return shutdown_err; }
    var buf: u8[64] = [0; 64];
    let n, read_err = r.receive_exact(peer, buf, 3000);
    if read_err == tcp::OK { return tcp::STATE; }
    if read_err != tcp::EOF { return read_err; }
    if buf[..n] != message { return tcp::INVALID; }
    print("Echo: ", buf[..n]);
    return 0;
}

fn main() {
    let argv = args();
    if argv.len != 2 { print("Usage: echo_client PORT"); exit(2); }
    let port, ok = parse_int(argv[1]);
    if !ok { exit(2); }
    var r = tcp::Runtime {};
    let err = r.start();
    if err != 0 {
        print("startup error ", err);
        if r.cleanup_error() != 0 {
            print("rollback error ", r.cleanup_error(), " retry ", r.stop());
        }
        exit(1);
    }
    let result = exchange(r, port);
    let rollback = r.cleanup_error();
    let cleanup = r.stop();
    if result != 0 || cleanup != 0 {
        print("client error ", result, " rollback ", rollback, " cleanup ", cleanup);
        exit(1);
    }
}

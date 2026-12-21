import pixy_net from "..";
import os;

// One connection per invocation. Port zero asks the OS for a free port.
fn serve(r: tcp::Runtime&, requested: i64) -> i32 {
    let listener, bind_err = r.listen("127.0.0.1", requested);
    if bind_err != 0 { return bind_err; }
    let port, port_err = r.local_port(listener);
    if port_err != 0 { return port_err; }
    print("READY ", port);
    flush_stdout();
    let peer, accept_err = r.accept(listener, 30000);
    if accept_err != 0 { return accept_err; }
    var buf: u8[65536] = [0; 65536];
    loop {
        let n, err = r.receive(peer, buf, 10000);
        if err == tcp::EOF { return r.shutdown_write(peer); }
        if err != 0 { return err; }
        let sent, write_err = r.send_all(peer, buf[..n], 10000);
        if write_err != 0 { return write_err; }
    }
}

fn main() {
    let argv = args();
    var port = 0;
    if argv.len == 2 {
        let number, ok = parse_int(argv[1]);
        if !ok { exit(2); }
        port = number;
    } else if argv.len != 1 { exit(2); }
    var r = tcp::Runtime {};
    let err = r.start();
    if err != 0 {
        print("startup error ", err);
        if r.cleanup_error() != 0 {
            print("rollback error ", r.cleanup_error(), " retry ", r.stop());
        }
        exit(1);
    }
    let result = serve(r, port);
    let rollback = r.cleanup_error();
    let cleanup = r.stop();
    if result != 0 || cleanup != 0 {
        print("server error ", result, " rollback ", rollback, " cleanup ", cleanup);
        exit(1);
    }
}

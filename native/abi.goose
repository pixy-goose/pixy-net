namespace pixy_native;

extern fn start(cleanup: i32&) -> i32 = "px_start";
extern fn stop() -> i32 = "px_stop";
extern fn close(s: u64) -> i32 = "px_close";
extern fn finish(s: u64) -> i32 = "px_finish";
extern fn ticket() -> i64 = "px_ticket";
extern fn now() -> i64 = "px_now";
extern fn open(host: const u8[:], port: i32, backlog: i32, deadline: i64, out: u64&, cleanup: i32&) -> i32 = "px_open";
extern fn connect_endpoint(ip: const u8[:], family: i32, port: i32, scope: u32, ms: i32, out: u64&, cleanup: i32&) -> i32 = "px_connect_endpoint";
extern fn port(s: u64, out: i32&) -> i32 = "px_port";
extern fn accept(s: u64, deadline: i64, out: u64&, cleanup: i32&) -> i32 = "px_accept";
extern fn send(s: u64, buf: const u8[:], deadline: i64, count: i32&) -> i32 = "px_send";
extern fn receive(s: u64, buf: u8[:], deadline: i64, count: i32&) -> i32 = "px_receive";

extern fn udp_endpoint(host: const u8[:], ip: u8[:], family: i32&) -> i32 = "px_udp_endpoint";
extern fn udp_bind(host: const u8[:], port: i32, out: u64&, cleanup: i32&) -> i32 = "px_udp_bind";
extern fn udp_send(s: u64, ip: const u8[:], family: i32, port: i32, scope: u32, src: const u8[:], ms: i32, count: i32&) -> i32 = "px_udp_send";
extern fn udp_receive(s: u64, dst: u8[:], ms: i32, count: i32&, ip: u8[:], family: i32&, port: i32&, scope: u32&) -> i32 = "px_udp_receive";

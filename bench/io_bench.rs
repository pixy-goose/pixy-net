//! Optional native control. Link against the same MSVC driver as the C++ loop.
#[repr(C)]
struct Slice<T> {
    ptr: *mut T,
    len: i64,
}
fn lend<T>(data: &mut [T]) -> Slice<T> {
    Slice { ptr: data.as_mut_ptr(), len: data.len() as i64 }
}

#[repr(C, packed)]
#[derive(Clone, Copy, Default, PartialEq)]
struct Peer {
    ip: [u8; 16],
    family: i32,
    port: i32,
    scope: u32,
}

#[repr(C, packed)]
#[derive(Clone, Copy, Default)]
struct Event {
    request: i64,
    socket: i64,
    kind: i32,
    count: i32,
    status: i32,
    peer: Peer,
}
const _: () = assert!(size_of::<Event>() == 56 && size_of::<Slice<Event>>() == 16);

unsafe extern "C" {
    fn px_now() -> i64;
    fn px_io_start(capacity: i32, id: *mut i64) -> i32;
    fn px_io_stop(id: i64, ms: i32) -> i32;
    fn px_io_bind(id: i64, host: Slice<u8>, port: i32, socket: *mut i64, bound: *mut i32) -> i32;
    fn px_io_receive(id: i64, socket: i64, token: *mut i64) -> i32;
    fn px_io_send(
        id: i64, socket: i64, ip: Slice<u8>, family: i32,
        port: i32, scope: u32, src: Slice<u8>, token: *mut i64,
    ) -> i32;
    fn px_io_poll(id: i64, dst: Slice<Event>, ms: i32, count: *mut i32) -> i32;
    fn px_io_take(id: i64, token: i64, dst: Slice<u8>, discard: i32) -> i32;
}

fn batch(
    id: i64, socket: i64, port: i32, size: usize, depth: usize, rounds: usize, corrupt: bool,
) -> (i64, i64) {
    let mut events = [Event::default(); 16];
    let mut requests = [0i64; 16];
    let mut tx = [90u8; 1200];
    let mut rx = [0u8; 1200];
    let mut peer = Peer { port, family: 4, ..Peer::default() };
    peer.ip[..4].copy_from_slice(&[127, 0, 0, 1]);
    let mut calls = 0;
    // The driver borrows these bounded views only until each call returns.
    let start = unsafe { px_now() };
    for base in 0..rounds / depth {
        let mut seen = [false; 8];
        for r in &mut requests[..depth] {
            assert_eq!(unsafe { px_io_receive(id, socket, r) }, 0);
        }
        tx[0] = base as u8;
        tx[1] = (base / 256) as u8;
        tx[2] = (rounds / 256) as u8;
        for i in 0..depth {
            tx[3] = i as u8;
            let status = unsafe {
                px_io_send(
                    id, socket, lend(&mut peer.ip), 4, port, 0,
                    lend(&mut tx[..size]), &mut requests[depth + i],
                )
            };
            assert_eq!(status, 0);
        }
        let mut left = 2 * depth;
        while left > 0 {
            let mut n = 0;
            assert_eq!(unsafe { px_io_poll(id, lend(&mut events), 2000, &mut n) }, 0);
            assert!(n > 0 && n as usize <= left && n as usize <= events.len());
            calls += 1;
            left -= n as usize;
            for event in &events[..n as usize] {
                assert!(event.socket == socket && event.status == 0 && event.count == size as i32 && event.request != 0);
                let offset = if event.kind == 1 { 0 } else { depth };
                let pending = &mut requests[offset..offset + depth];
                *pending.iter_mut().find(|r| **r == event.request).unwrap() = 0;
                if event.kind == 2 { continue; }
                assert!(event.kind == 1 && event.peer == peer);
                assert_eq!(unsafe { px_io_take(id, event.request, lend(&mut rx[..size]), 0) }, 0);
                if corrupt && base == 0 { rx[size - 1] = 0; }
                let index = rx[3] as usize;
                assert!(index < depth && !seen[index]);
                seen[index] = true;
                tx[3] = rx[3];
                if rx[..size] != tx[..size] { return (-1, calls); }
            }
        }
    }
    (unsafe { px_now() } - start, calls)
}

fn main() {
    let args: Vec<_> = std::env::args().collect();
    let size = args[2].parse().unwrap();
    let depth = args[3].parse().unwrap();
    assert!(matches!(size, 64 | 1200) && matches!(depth, 1 | 8));
    let (mut id, mut socket, mut port) = (0, 0, 0);
    let mut host = *b"127.0.0.1";
    unsafe {
        assert_eq!(px_io_start(1200, &mut id), 0);
        assert_eq!(px_io_bind(id, lend(&mut host), 0, &mut socket, &mut port), 0);
    }
    assert!(batch(id, socket, port, size, depth, 256, false).0 > 0);
    let (elapsed, calls) = batch(id, socket, port, size, depth, 4096, args[4] == "bad");
    assert_eq!(unsafe { px_io_stop(id, 2000) }, 0);
    if elapsed == -1 { println!("corrupt payload"); std::process::exit(1); }
    assert!(elapsed > 0);
    println!("{elapsed},{calls}");
}

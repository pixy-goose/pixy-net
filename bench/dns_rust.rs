// Windows x64 MSVC benchmark only. The common harness owns Winsock startup.
use std::ffi::c_void;
use std::mem::MaybeUninit;
use std::ptr::{null, null_mut};
use std::time::Instant;

const AF_UNSPEC: i32 = 0;
const AF_INET: i32 = 2;
const AF_INET6: i32 = 23;
const CAPACITY: usize = 16;

#[repr(C)]
struct Bytes {
    data: *const u8,
    len: i64,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
#[repr(C)]
struct Endpoint {
    ip: [u8; 16],
    family: i32,
    port: i32,
    scope: u32,
}

#[repr(C)]
struct Endpoints {
    data: *const Endpoint,
    len: i64,
}

#[repr(C)]
struct AddrInfo {
    flags: i32,
    family: i32,
    socktype: i32,
    protocol: i32,
    addrlen: usize,
    canonname: *mut u16,
    addr: *const c_void,
    next: *mut AddrInfo,
}

#[repr(C)]
struct SockAddrIn {
    family: u16,
    port: u16,
    ip: [u8; 4],
    zero: [u8; 8],
}

#[repr(C)]
struct SockAddrIn6 {
    family: u16,
    port: u16,
    flow: u32,
    ip: [u8; 16],
    scope: u32,
}

const _: () = {
    assert!(size_of::<Bytes>() == 16 && size_of::<Endpoints>() == 16);
    assert!(size_of::<Endpoint>() == 28 && std::mem::offset_of!(Endpoint, scope) == 24);
    assert!(size_of::<AddrInfo>() == 48 && std::mem::offset_of!(AddrInfo, addr) == 32);
    assert!(size_of::<SockAddrIn>() == 16 && std::mem::offset_of!(SockAddrIn, ip) == 4);
    assert!(size_of::<SockAddrIn6>() == 28 && std::mem::offset_of!(SockAddrIn6, ip) == 8);
};

#[link(name = "kernel32")]
unsafe extern "system" {
    fn MultiByteToWideChar(
        code_page: u32, flags: u32, src: *const u8, len: i32, dst: *mut u16, cap: i32,
    ) -> i32;
}

#[link(name = "ws2_32")]
unsafe extern "system" {
    fn GetAddrInfoW(
        name: *const u16, service: *const u16, hints: *const AddrInfo, result: *mut *mut AddrInfo,
    ) -> i32;
    fn FreeAddrInfoW(result: *mut AddrInfo);
}

struct Answer(*mut AddrInfo);

impl Drop for Answer {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: Answer exclusively owns the head returned by GetAddrInfoW.
            unsafe { FreeAddrInfoW(self.0) };
        }
    }
}

impl Answer {
    fn materialize(&self, family: i32, port: i32, dst: &mut [Endpoint]) -> Option<usize> {
        let mut count = 0;
        let mut next = self.0;
        // SAFETY: Winsock owns and guarantees the linked list and its address
        // buffers until this Answer is dropped. Check each address before reading it.
        while let Some(entry) = unsafe { next.as_ref() } {
            next = entry.next;
            if family != AF_UNSPEC && entry.family != family {
                continue;
            }
            let required = match entry.family {
                AF_INET => size_of::<SockAddrIn>(),
                AF_INET6 => size_of::<SockAddrIn6>(),
                _ => continue,
            };
            if entry.addr.is_null() || entry.addrlen < required {
                return None;
            }
            let slot = dst.get_mut(count)?;
            if entry.family == AF_INET {
                let addr = unsafe { &*entry.addr.cast::<SockAddrIn>() };
                if addr.family != AF_INET as u16 {
                    return None;
                }
                let mut ip = [0; 16];
                ip[..4].copy_from_slice(&addr.ip);
                *slot = Endpoint { ip, family: 4, port, scope: 0 };
            } else {
                let addr = unsafe { &*entry.addr.cast::<SockAddrIn6>() };
                if addr.family != AF_INET6 as u16 {
                    return None;
                }
                *slot = Endpoint { ip: addr.ip, family: 6, port, scope: addr.scope };
            }
            count += 1;
        }
        Some(count)
    }
}

fn resolve(host: &[u8], family: i32, port: i32, dst: &mut [Endpoint]) -> Option<usize> {
    if host.is_empty() || host.len() > 254 || host.contains(&0) || !(1..=65535).contains(&port) {
        return None;
    }
    let mut name = MaybeUninit::<[u16; 255]>::uninit();
    let name = name.as_mut_ptr().cast::<u16>();
    // CP_UTF8 and MB_ERR_INVALID_CHARS. The last unit is reserved for NUL.
    let n = unsafe {
        MultiByteToWideChar(65001, 8, host.as_ptr(), host.len() as i32, name, 254)
    };
    if n == 0 {
        return None;
    }
    // The conversion initialized n units. Windows reads only up to this terminator.
    unsafe { name.add(n as usize).write(0) };
    let hints = AddrInfo {
        flags: 0, family, socktype: 0, protocol: 0, addrlen: 0,
        canonname: null_mut(), addr: null(), next: null_mut(),
    };
    let mut answer = Answer(null_mut());
    if unsafe { GetAddrInfoW(name, null(), &hints, &mut answer.0) } != 0 {
        return None;
    }
    answer.materialize(family, port, dst)
}

// SAFETY: The harness lends an initialized host and expected endpoints for
// this batch only. Endpoints can be unaligned in the Goose representation,
// so copy each reference value with read_unaligned before starting the timer.
#[unsafe(no_mangle)]
unsafe extern "C" fn dns_control(
    host: Bytes, filter: i32, port: i32, expected: Endpoints, rounds: i64,
) -> i64 {
    if !(1..=254).contains(&host.len) || host.data.is_null()
        || !(1..=CAPACITY as i64).contains(&expected.len) || expected.data.is_null()
    {
        return -1;
    }
    let family = match filter {
        0 => AF_UNSPEC,
        4 => AF_INET,
        6 => AF_INET6,
        _ => return -1,
    };
    let host = unsafe { std::slice::from_raw_parts(host.data, host.len as usize) };
    let count = expected.len as usize;
    let mut reference = [Endpoint::default(); CAPACITY];
    for (i, value) in reference[..count].iter_mut().enumerate() {
        *value = unsafe { expected.data.add(i).read_unaligned() };
    }
    let mut peers = [Endpoint::default(); CAPACITY];
    let start = Instant::now();
    for _ in 0..rounds {
        if resolve(host, family, port, &mut peers) != Some(count)
            || peers[..count] != reference[..count]
        {
            return -1;
        }
    }
    start.elapsed().as_micros() as i64
}

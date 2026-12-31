#include "windows_internal.h"
enum { UDP_SHORT_SEND = -6 };

int32_t px_udp_endpoint(bytes host, bytes ip, int32_t *family) {
    if (ip.len != 16) return INVALID_INPUT;
    SOCKADDR_STORAGE addr;
    int len;
    int err = px_parse_address(host, 0, &addr, &len);
    if (err) return err;
    int32_t port;
    uint32_t scope;
    return px_unpack_peer((const SOCKADDR *)&addr, ip, family, &port, &scope);
}

int32_t px_udp_bind(bytes host, int32_t port, uint64_t *out, int32_t *cleanup) {
    *cleanup = 0;
    SOCKADDR_STORAGE addr;
    int len;
    int err = px_parse_address(host, port, &addr, &len);
    if (err) return err;
    SOCKET s = socket(addr.ss_family, SOCK_DGRAM, IPPROTO_UDP);
    if (s == INVALID_SOCKET) return WSAGetLastError();
    err = px_nonblocking(s);
    if (!err) err = px_exclusive(s);
    if (!err) err = px_status(bind(s, (SOCKADDR *)&addr, len));
    return px_complete_open(s, err, out, cleanup);
}

// Deadline zero requests one immediate attempt. Never split a datagram.
static int32_t send_until(uint64_t s, bytes ip, int32_t family, int32_t port,
                          uint32_t scope, bytes src, int64_t deadline, int32_t *count) {
    *count = 0;
    if (src.len < 0) return INVALID_INPUT;
    SOCKADDR_INET addr;
    int len;
    int status = px_pack_peer(ip, family, port, scope, &addr, &len);
    if (status) return status;
    // IP payload ceilings without IPv4 options, IPv6 extensions or jumbograms.
    if (src.len > (family == 4 ? 65507 : 65527)) return WSAEMSGSIZE;
    const char *data = src.len ? (const char *)src.data : "";
    for (;;) {
        if (deadline && px_now() >= deadline) return DEADLINE;
        int n = sendto(s, data, (int)src.len, 0, (SOCKADDR *)&addr, len);
        if (n != SOCKET_ERROR) {
            *count = n;
            return n == src.len ? 0 : UDP_SHORT_SEND;
        }
        int err = WSAGetLastError();
        if (err != WSAEWOULDBLOCK || !deadline) return err;
        err = px_wait(s, PX_WRITABLE, deadline, NULL);
        if (err) return err;
    }
}

static int32_t receive_until(uint64_t s, bytes dst, int64_t deadline, int32_t *count,
                             bytes ip, int32_t *family, int32_t *port, uint32_t *scope) {
    *count = 0;
    if (ip.len != 16 || dst.len < 0) return INVALID_INPUT;
    int cap = dst.len > INT_MAX ? INT_MAX : (int)dst.len;
    char dummy;
    char *data = cap ? (char *)dst.data : &dummy;
    for (;;) {
        SOCKADDR_STORAGE from = {0};
        int len = sizeof from;
        if (deadline && px_now() >= deadline) return DEADLINE;
        int n = recvfrom(s, data, cap, 0, (SOCKADDR *)&from, &len);
        int err = n == SOCKET_ERROR ? WSAGetLastError() : 0;
        if (err == WSAEWOULDBLOCK && deadline) {
            err = px_wait(s, PX_READABLE, deadline, NULL);
            if (err) return err;
            continue;
        }
        if (err && err != WSAEMSGSIZE) return err;
        // WSAEMSGSIZE consumes the message and fills the available prefix.
        // A successful zero is an empty packet, including with a zero cap.
        int status = px_unpack_peer((const SOCKADDR *)&from, ip, family, port, scope);
        if (status && !err) return status;
        *count = err ? cap : n;
        return err;
    }
}

// One ABI call per datagram, including the clock read and all waits.
// Widen before scaling. Immediate operations need no clock read.
static int64_t udp_deadline(int32_t ms) {
    return ms ? px_now() + (int64_t)ms * 1000 : 0;
}

int32_t px_udp_send(uint64_t s, bytes ip, int32_t family, int32_t port,
                    uint32_t scope, bytes src, int32_t ms, int32_t *count) {
    return send_until(s, ip, family, port, scope, src, udp_deadline(ms), count);
}

int32_t px_udp_receive(uint64_t s, bytes dst, int32_t ms, int32_t *count,
                       bytes ip, int32_t *family, int32_t *port, uint32_t *scope) {
    return receive_until(s, dst, udp_deadline(ms), count, ip, family, port, scope);
}

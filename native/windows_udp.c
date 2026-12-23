#include "windows_internal.h"
enum { UDP_SHORT_SEND = -6 };

// Public endpoints use network-order octets and host-order scalars. Only
// this translation unit needs the SDK's address layout for UDP.
static int unpack_peer(const SOCKADDR_STORAGE *src, bytes ip, int32_t *family,
                       int32_t *port, uint32_t *scope) {
    if (src->ss_family == AF_INET) {
        const SOCKADDR_IN *v4 = (const SOCKADDR_IN *)src;
        memcpy(ip.data, &v4->sin_addr, 4);
        memset(ip.data + 4, 0, 12);
        *family = 4;
        *port = ntohs(v4->sin_port);
        *scope = 0;
    } else if (src->ss_family == AF_INET6) {
        const SOCKADDR_IN6 *v6 = (const SOCKADDR_IN6 *)src;
        memcpy(ip.data, &v6->sin6_addr, 16);
        *family = 6;
        *port = ntohs(v6->sin6_port);
        *scope = v6->sin6_scope_id;
    } else {
        return WSAEAFNOSUPPORT;
    }
    return 0;
}

int32_t px_udp_endpoint(bytes host, bytes ip, int32_t *family) {
    if (ip.len != 16) return INVALID_INPUT;
    SOCKADDR_STORAGE addr;
    int len;
    int err = px_parse_address(host, 0, &addr, &len);
    if (err) return err;
    int32_t port;
    uint32_t scope;
    return unpack_peer(&addr, ip, family, &port, &scope);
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
    if (ip.len != 16 || port < 1 || port > 65535 || src.len < 0) return INVALID_INPUT;
    SOCKADDR_INET addr = {0};
    int len;
    if (family == 4 && !scope) {
        addr.Ipv4.sin_family = AF_INET;
        addr.Ipv4.sin_port = htons((u_short)port);
        memcpy(&addr.Ipv4.sin_addr, ip.data, 4);
        len = sizeof addr.Ipv4;
    } else if (family == 6) {
        addr.Ipv6.sin6_family = AF_INET6;
        addr.Ipv6.sin6_port = htons((u_short)port);
        addr.Ipv6.sin6_scope_id = scope;
        memcpy(&addr.Ipv6.sin6_addr, ip.data, 16);
        len = sizeof addr.Ipv6;
    } else {
        return INVALID_INPUT;
    }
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
        int status = unpack_peer(&from, ip, family, port, scope);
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

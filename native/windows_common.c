#include "windows_internal.h"

int32_t px_start(int32_t *cleanup) {
    *cleanup = 0;
    WSADATA data;
    int err = WSAStartup(MAKEWORD(2, 2), &data);
    if (err) return err;
    if (data.wVersion == MAKEWORD(2, 2)) return 0;
    if (WSACleanup() == SOCKET_ERROR) *cleanup = WSAGetLastError();
    return WSAVERNOTSUPPORTED;
}

int32_t px_stop(void) { return px_status(WSACleanup()); }
int32_t px_close(uint64_t s) { return px_status(closesocket(s)); }

// A recycled slot, even in a different runtime, must reject old tokens.
int64_t px_ticket(void) {
    static volatile LONG64 next;
    return InterlockedIncrement64(&next);
}

// Absolute microseconds. Split whole seconds before scaling long uptimes.
int64_t px_now(void) {
    LARGE_INTEGER clock, frequency;
    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&clock);
    int64_t ticks = clock.QuadPart, hz = frequency.QuadPart;
    if (hz == 10000000) return ticks / 10;
    return (ticks / hz) * 1000000 + (ticks % hz) * 1000000 / hz;
}

// Preserve the primary failure. If rollback failed, the owner must retain
// the handle for stop() even though no usable socket is returned to the caller.
int px_complete_open(SOCKET s, int err, uint64_t *out, int32_t *cleanup) {
    if (err) *cleanup = px_close(s);
    if (!err || *cleanup) *out = s;
    return err;
}

int px_parse_address(bytes host, int port, SOCKADDR_STORAGE *address, int *size) {
    char text[INET6_ADDRSTRLEN];
    if (host.len <= 0 || (size_t)host.len >= sizeof text ||
        memchr(host.data, 0, (size_t)host.len)) return INVALID_INPUT;
    memcpy(text, host.data, (size_t)host.len);
    text[host.len] = 0;
    memset(address, 0, sizeof *address);
    int parsed;
    if (strchr(text, ':')) {
        SOCKADDR_IN6 *v6 = (SOCKADDR_IN6 *)address;
        v6->sin6_family = AF_INET6;
        v6->sin6_port = htons((u_short)port);
        *size = sizeof *v6;
        parsed = InetPtonA(AF_INET6, text, &v6->sin6_addr);
    } else {
        SOCKADDR_IN *v4 = (SOCKADDR_IN *)address;
        v4->sin_family = AF_INET;
        v4->sin_port = htons((u_short)port);
        *size = sizeof *v4;
        parsed = InetPtonA(AF_INET, text, &v4->sin_addr);
    }
    if (parsed == SOCKET_ERROR) return WSAGetLastError();
    return parsed == 1 ? 0 : INVALID_INPUT;
}

int32_t px_port(uint64_t s, int32_t *port) {
    SOCKADDR_STORAGE addr;
    int len = sizeof addr;
    if (getsockname(s, (SOCKADDR *)&addr, &len)) return WSAGetLastError();
    *port = ntohs(addr.ss_family == AF_INET6 ? ((SOCKADDR_IN6 *)&addr)->sin6_port
                                             : ((SOCKADDR_IN *)&addr)->sin_port);
    return 0;
}

int px_nonblocking(SOCKET s) {
    u_long mode = 1;
    return px_status(ioctlsocket(s, FIONBIO, &mode));
}

int px_exclusive(SOCKET s) {
    int on = 1;
    return px_status(setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (char *)&on, sizeof on));
}

int px_wait(SOCKET s, enum px_interest interest, int64_t deadline, fd_set *exceptions) {
    for (;;) {
        int64_t remaining = deadline - px_now();
        if (remaining <= 0) return DEADLINE;
        struct timeval tv = { (long)(remaining / 1000000), (long)(remaining % 1000000) };
        fd_set ready;
        FD_ZERO(&ready);
        FD_SET(s, &ready);
        if (exceptions) {
            FD_ZERO(exceptions);
            FD_SET(s, exceptions);
        }
        int n = select(0, interest == PX_READABLE ? &ready : NULL,
                       interest == PX_WRITABLE ? &ready : NULL, exceptions, &tv);
        if (n == SOCKET_ERROR) return WSAGetLastError();
        if (n > 0) return 0;
        // Recheck the clock and rebuild the sets after a short OS wait.
    }
}

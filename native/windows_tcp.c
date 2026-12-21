#include "windows_internal.h"

enum { END_OF_STREAM = -3 };

int32_t px_finish(uint64_t s) { return px_status(shutdown(s, SD_SEND)); }

static int parse(bytes host, int port, SOCKADDR_STORAGE *address, int *size) {
    char text[INET6_ADDRSTRLEN];
    if (host.len <= 0 || (size_t)host.len >= sizeof text ||
        memchr(host.data, 0, (size_t)host.len)) return INVALID_INPUT;
    memcpy(text, host.data, (size_t)host.len);
    text[host.len] = 0;
    memset(address, 0, sizeof *address);
    if (strchr(text, ':')) {
        SOCKADDR_IN6 *v6 = (SOCKADDR_IN6 *)address;
        v6->sin6_family = AF_INET6;
        v6->sin6_port = htons((u_short)port);
        *size = sizeof *v6;
        if (InetPtonA(AF_INET6, text, &v6->sin6_addr) != 1) return INVALID_INPUT;
    } else {
        SOCKADDR_IN *v4 = (SOCKADDR_IN *)address;
        v4->sin_family = AF_INET;
        v4->sin_port = htons((u_short)port);
        *size = sizeof *v4;
        if (InetPtonA(AF_INET, text, &v4->sin_addr) != 1) return INVALID_INPUT;
    }
    return 0;
}

enum operation { READABLE, WRITABLE, CONNECTING };

// A nonblocking connect can complete in either the write or exception set.
static int wait_for(SOCKET s, enum operation op, int64_t deadline) {
    for (;;) {
        int64_t remaining = deadline - px_now();
        if (remaining <= 0) return DEADLINE;
        struct timeval tv = { (long)(remaining / 1000000), (long)(remaining % 1000000) };
        fd_set ready, failed;
        FD_ZERO(&ready);
        FD_SET(s, &ready);
        failed = ready;
        int n = select(0, op == READABLE ? &ready : NULL,
                       op == READABLE ? NULL : &ready,
                       op == CONNECTING ? &failed : NULL, &tv);
        if (n == SOCKET_ERROR) return WSAGetLastError();
        if (n == 0) continue; // Recheck the clock after a short OS wait.
        if (op == CONNECTING) {
            if (px_now() >= deadline) return DEADLINE;
            int err = 0, len = sizeof err;
            if (getsockopt(s, SOL_SOCKET, SO_ERROR, (char *)&err, &len))
                return WSAGetLastError();
            if (err) return err;
            if (FD_ISSET(s, &failed)) return WSAECONNABORTED;
        }
        return 0;
    }
}

static int configure(SOCKET s, int listener) {
    u_long mode = 1;
    if (ioctlsocket(s, FIONBIO, &mode)) return WSAGetLastError();
    int on = 1;
    if (!listener)
        return px_status(setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (char *)&on, sizeof on));
    return px_status(setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (char *)&on, sizeof on));
}

// A positive backlog selects listen. A client supplies an absolute deadline.
int32_t px_open(bytes host, int32_t port, int32_t backlog, int64_t deadline, uint64_t *out, int32_t *cleanup) {
    *cleanup = 0;
    SOCKADDR_STORAGE addr;
    int len;
    int err = parse(host, port, &addr, &len);
    if (err) return err;
    SOCKET s = socket(addr.ss_family, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return WSAGetLastError();
    err = configure(s, backlog != 0);
    if (!err && backlog) {
        err = px_status(bind(s, (SOCKADDR *)&addr, len));
        if (!err) err = px_status(listen(s, backlog));
    } else if (!err) {
        if (px_now() >= deadline) err = DEADLINE;
        else err = px_status(connect(s, (SOCKADDR *)&addr, len));
        if (err == WSAEWOULDBLOCK) err = wait_for(s, CONNECTING, deadline);
    }
    return px_complete_open(s, err, out, cleanup);
}

int32_t px_port(uint64_t s, int32_t *port) {
    SOCKADDR_STORAGE addr;
    int len = sizeof addr;
    if (getsockname(s, (SOCKADDR *)&addr, &len)) return WSAGetLastError();
    *port = ntohs(addr.ss_family == AF_INET6 ? ((SOCKADDR_IN6 *)&addr)->sin6_port
                                             : ((SOCKADDR_IN *)&addr)->sin_port);
    return 0;
}

int32_t px_accept(uint64_t s, int64_t deadline, uint64_t *out, int32_t *cleanup) {
    *cleanup = 0;
    for (;;) {
        if (px_now() >= deadline) return DEADLINE;
        SOCKET peer = accept(s, NULL, NULL);
        if (peer != INVALID_SOCKET) {
            int err = configure(peer, 0);
            return px_complete_open(peer, err, out, cleanup);
        }
        int err = WSAGetLastError();
        if (err != WSAEWOULDBLOCK) return err;
        err = wait_for(s, READABLE, deadline);
        if (err) return err;
    }
}

// One successful transfer at most. Never retain the slice across a return.
static int transfer(SOCKET s, bytes buf, int64_t deadline, int32_t *count, int writing) {
    int len = buf.len > INT_MAX ? INT_MAX : (int)buf.len;
    for (;;) {
        if (px_now() >= deadline) return DEADLINE;
        int n = writing ? send(s, (const char *)buf.data, len, 0)
                        : recv(s, (char *)buf.data, len, 0);
        if (n > 0) { *count = n; return 0; }
        if (n == 0) return writing ? WSAECONNABORTED : END_OF_STREAM;
        int err = WSAGetLastError();
        if (err != WSAEWOULDBLOCK) return err;
        err = wait_for(s, writing ? WRITABLE : READABLE, deadline);
        if (err) return err;
    }
}

int32_t px_send(uint64_t s, bytes buf, int64_t deadline, int32_t *count) {
    return transfer(s, buf, deadline, count, 1);
}
int32_t px_receive(uint64_t s, bytes buf, int64_t deadline, int32_t *count) {
    return transfer(s, buf, deadline, count, 0);
}

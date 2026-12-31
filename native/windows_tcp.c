#include "windows_internal.h"

enum { END_OF_STREAM = -3 };

int32_t px_finish(uint64_t s) { return px_status(shutdown(s, SD_SEND)); }

// Winsock signals a pending connect in the write or exception set.
static int wait_for_connect(SOCKET s, int64_t deadline) {
    fd_set failed;
    int err = px_wait(s, PX_WRITABLE, deadline, &failed);
    if (err) return err;
    if (px_now() >= deadline) return DEADLINE;
    int pending = 0, len = sizeof pending;
    if (getsockopt(s, SOL_SOCKET, SO_ERROR, (char *)&pending, &len))
        return WSAGetLastError();
    if (pending) return pending;
    return FD_ISSET(s, &failed) ? WSAECONNABORTED : 0;
}

static int configure(SOCKET s, int listener) {
    int err = px_nonblocking(s);
    if (err) return err;
    if (listener) return px_exclusive(s);
    int on = 1;
    return px_status(setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (char *)&on, sizeof on));
}

// A positive backlog selects listen. A client supplies an absolute deadline.
static int open_address(const SOCKADDR *addr, int len, int32_t backlog, int64_t deadline,
                        uint64_t *out, int32_t *cleanup) {
    SOCKET s = socket(addr->sa_family, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return WSAGetLastError();
    int err = configure(s, backlog != 0);
    if (!err && backlog) {
        err = px_status(bind(s, addr, len));
        if (!err) err = px_status(listen(s, backlog));
    } else if (!err) {
        if (px_now() >= deadline) err = DEADLINE;
        else err = px_status(connect(s, addr, len));
        if (err == WSAEWOULDBLOCK) err = wait_for_connect(s, deadline);
    }
    return px_complete_open(s, err, out, cleanup);
}

int32_t px_open(bytes host, int32_t port, int32_t backlog, int64_t deadline, uint64_t *out, int32_t *cleanup) {
    *cleanup = 0;
    SOCKADDR_STORAGE addr;
    int len;
    int err = px_parse_address(host, port, &addr, &len);
    if (err) return err;
    return open_address((SOCKADDR *)&addr, len, backlog, deadline, out, cleanup);
}

int32_t px_connect_endpoint(bytes ip, int32_t family, int32_t port, uint32_t scope,
                            int32_t ms, uint64_t *out, int32_t *cleanup) {
    *cleanup = 0;
    int64_t deadline = px_now() + (int64_t)ms * 1000;
    SOCKADDR_INET addr;
    int len;
    int err = px_pack_peer(ip, family, port, scope, &addr, &len);
    if (err) return err;
    return open_address((SOCKADDR *)&addr, len, 0, deadline, out, cleanup);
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
        err = px_wait(s, PX_READABLE, deadline, NULL);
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
        err = px_wait(s, writing ? PX_WRITABLE : PX_READABLE, deadline, NULL);
        if (err) return err;
    }
}

int32_t px_send(uint64_t s, bytes buf, int64_t deadline, int32_t *count) {
    return transfer(s, buf, deadline, count, 1);
}
int32_t px_receive(uint64_t s, bytes buf, int64_t deadline, int32_t *count) {
    return transfer(s, buf, deadline, count, 0);
}

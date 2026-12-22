// Direct Winsock baseline. No Goose calls, PIXY UDP adapter or handle
// table in either timed loop. Use the same clock, options and wait helper.
#include "../native/windows_internal.h"

enum { CORRUPT = -100 };

static int attempt(SOCKET s, SOCKADDR_STORAGE *addr, int addrlen,
                   char *data, int size, int writing) {
    int64_t deadline = px_now() + 5000000;
    for (;;) {
        int len = addrlen;
        if (px_now() >= deadline) return DEADLINE;
        int n = writing ? sendto(s, data, size, 0, (SOCKADDR *)addr, len)
                        : recvfrom(s, data, size, 0, (SOCKADDR *)addr, &len);
        if (n != SOCKET_ERROR) return n == size ? 0 : CORRUPT;
        int err = WSAGetLastError();
        if (err != WSAEWOULDBLOCK) return err;
        err = px_wait(s, writing ? PX_WRITABLE : PX_READABLE, deadline, NULL);
        if (err) return err;
    }
}

static int same_peer(const SOCKADDR_STORAGE *a, const SOCKADDR_STORAGE *b) {
    if (a->ss_family != b->ss_family) return 0;
    if (a->ss_family == AF_INET) {
        const SOCKADDR_IN *x = (const SOCKADDR_IN *)a, *y = (const SOCKADDR_IN *)b;
        return x->sin_port == y->sin_port && x->sin_addr.s_addr == y->sin_addr.s_addr;
    }
    const SOCKADDR_IN6 *x = (const SOCKADDR_IN6 *)a, *y = (const SOCKADDR_IN6 *)b;
    return x->sin6_port == y->sin6_port && x->sin6_scope_id == y->sin6_scope_id &&
           !memcmp(&x->sin6_addr, &y->sin6_addr, sizeof x->sin6_addr);
}

static int batch(SOCKET s, SOCKADDR_STORAGE *target, int len, int size,
                 int count, int tag, char *tx, char *rx, int64_t *elapsed) {
    int64_t start = px_now();
    for (int i = 0; i < count; ++i) {
        tx[0] = (char)i;
        tx[1] = (char)(i / 256);
        tx[2] = (char)tag;
        int err = attempt(s, target, len, tx, size, 1);
        if (err) return err;
        SOCKADDR_STORAGE from;
        err = attempt(s, &from, sizeof from, rx, size, 0);
        if (err) return err;
        if (!same_peer(target, &from) || memcmp(tx, rx, size)) return CORRUPT;
    }
    *elapsed = px_now() - start;
    return 0;
}

int32_t px_udp_bench(bytes host, int32_t port, int32_t size, int32_t rounds, int64_t *elapsed) {
    char tx[32768], rx[32768];
    if (size < 3 || size > sizeof tx) return INVALID_INPUT;
    int32_t cleanup;
    int err = px_start(&cleanup);
    if (err) {
        if (cleanup) px_stop();
        return err;
    }
    SOCKADDR_STORAGE local, target;
    int len;
    SOCKET s = INVALID_SOCKET;
    err = px_parse_address(host, 0, &local, &len);
    if (!err) err = px_parse_address(host, port, &target, &len);
    if (!err) {
        s = socket(target.ss_family, SOCK_DGRAM, IPPROTO_UDP);
        if (s == INVALID_SOCKET) err = WSAGetLastError();
    }
    if (!err) err = px_nonblocking(s);
    if (!err) err = px_exclusive(s);
    if (!err) err = px_status(bind(s, (SOCKADDR *)&local, len));
    for (int i = 0; i < size; ++i) tx[i] = (char)(i * 17 + 1);
    if (!err) err = batch(s, &target, len, size, 128, 0, tx, rx, elapsed);
    if (!err) err = batch(s, &target, len, size, rounds, 1, tx, rx, elapsed);
    if (s != INVALID_SOCKET) {
        int closed = px_close(s);
        if (closed) err = closed;
    }
    int stopped = px_stop();
    return stopped ? stopped : err;
}

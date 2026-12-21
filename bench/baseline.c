// The same nonblocking transport as PIXY. All timed client work is native C.
#include "../native/windows_common.c"
#include "../native/windows_tcp.c"

enum { IO_ERROR = -1, CORRUPT = -100 };

static int full(SOCKET s, uint8_t *data, int len, int writing) {
    int64_t deadline = px_now() + 5000000;
    for (int pos = 0; pos < len;) {
        bytes suffix = { data + pos, len - pos };
        int32_t n = 0;
        int err = writing ? px_send(s, suffix, deadline, &n)
                          : px_receive(s, suffix, deadline, &n);
        if (err || n <= 0) return IO_ERROR;
        pos += n;
    }
    return 0;
}

static int64_t rounds(SOCKET s, uint8_t *tx, uint8_t *rx, int len, int count) {
    LARGE_INTEGER start, end, hz;
    QueryPerformanceFrequency(&hz);
    QueryPerformanceCounter(&start);
    for (int i = 0; i < count; ++i) {
        tx[0] = (uint8_t)i;
        tx[1] = (uint8_t)(i / 256);
        tx[2] = (uint8_t)count;
        if (full(s, tx, len, 1) || full(s, rx, len, 0)) return IO_ERROR;
        if (memcmp(tx, rx, len)) return CORRUPT;
    }
    QueryPerformanceCounter(&end);
    return (int64_t)((end.QuadPart - start.QuadPart) * 1e9 / hz.QuadPart);
}

static int measure(SOCKET s, int64_t *small, int64_t *large) {
    uint8_t tx[65536], rx[65536];
    for (int i = 0; i < 65536; ++i) tx[i] = (uint8_t)(i * 17 + 1);
    int64_t warm = rounds(s, tx, rx, 32, 256);
    if (warm < 0) return (int)warm;
    *small = rounds(s, tx, rx, 32, 5000);
    if (*small < 0) return (int)*small;
    warm = rounds(s, tx, rx, 65536, 16);
    if (warm < 0) return (int)warm;
    *large = rounds(s, tx, rx, 65536, 512);
    if (*large < 0) return (int)*large;
    return px_finish(s);
}

int32_t px_baseline(int32_t port, int64_t *small, int64_t *large) {
    bytes host = { (uint8_t *)"127.0.0.1", 9 };
    uint64_t s = 0;
    int32_t cleanup;
    int err = px_start(&cleanup);
    if (err) {
        if (cleanup) return px_stop() ? IO_ERROR : err;
        return err;
    }
    err = px_open(host, port, 0, px_now() + 5000000, &s, &cleanup);
    int owned = !err || cleanup;
    if (!err) err = measure(s, small, large);
    if (owned && px_close(s)) err = IO_ERROR;
    if (px_stop()) err = IO_ERROR;
    return err;
}

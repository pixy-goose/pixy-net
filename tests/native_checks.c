// Compile the production adapter with a controlled clock and Winsock calls.
// No hooks or runtime indirection in the shipped library.
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdint.h>

static int64_t ticks, wake, waited;
static int64_t fake_hz = 10000000;
static int attempts, short_wait;

static int fake_select(const struct timeval *tv) {
    waited = tv->tv_sec * 1000000LL + tv->tv_usec;
    if (short_wait) {
        short_wait = 0;
        ticks += 10;
        return 0;
    }
    ticks = wake;
    return 1;
}

static int try_io(void) {
    if (++attempts > 1) return 1;
    WSASetLastError(WSAEWOULDBLOCK);
    return SOCKET_ERROR;
}

static int fail_config, fail_cleanup;
static int fail_with(int error) {
    WSASetLastError(error);
    return SOCKET_ERROR;
}

#define WSAStartup(v,p) ((p)->wVersion = 1, 0)
#define WSACleanup() (fail_cleanup ? fail_with(WSAENOBUFS) : 0)
#define socket(a,k,p) ((SOCKET)42)
#define ioctlsocket(s,o,v) (fail_config ? fail_with(WSAEINVAL) : 0)
#define setsockopt(s,l,k,v,n) 0
#define closesocket(s) (fail_cleanup ? fail_with(WSAENOBUFS) : 0)
#define QueryPerformanceCounter(p) ((p)->QuadPart = ticks)
#define QueryPerformanceFrequency(p) ((p)->QuadPart = fake_hz)
#define select(n,r,w,e,t) fake_select(t)
#define send(s,p,n,f) try_io()
#define recv(s,p,n,f) try_io()
#define accept(s,a,n) ((SOCKET)try_io())
#define connect(s,a,n) try_io()
#include "../native/windows_common.c"
#include "../native/windows_tcp.c"

#define CHECK(expr) do { if (!(expr)) return __LINE__; } while (0)

int32_t check_slice(bytes src, bytes dst, int32_t *count, uint64_t *token) {
    CHECK(src.len == 4 && dst.len == 4 && !memcmp(src.data, "test", 4));
    memcpy(dst.data, src.data, 4);
    *count = 4;
    *token = 0x1234567887654321ULL;
    return -1234;
}

int32_t native_checks(void) {
    uint8_t value = 0;
    bytes buf = { &value, 1 };
    uint64_t peer = 0;
    int32_t count = 0, cleanup = 0;
    bytes host = { (uint8_t *)"127.0.0.1", 9 };
    fake_hz = 3000000;
    ticks = 3000000000000369LL;
    CHECK(px_now() == 1000000000000123LL);
    fake_hz = 10000000;
    ticks = 10000000000001230LL;
    int64_t limit = 1000000000000123LL;
    CHECK(px_now() == limit);
    CHECK(px_send(1, buf, limit, &count) == DEADLINE);
    CHECK(px_receive(1, buf, limit, &count) == DEADLINE);
    CHECK(px_accept(1, limit, &peer, &cleanup) == DEADLINE);
    CHECK(px_open(host, 1, 0, limit, &peer, &cleanup) == DEADLINE);
    CHECK(!attempts && !count && !peer);

    // 777 us left when the socket blocks. Late readiness cannot start I/O.
    ticks -= 7780;
    short_wait = 1;
    wake = limit * 10 + 10;
    CHECK(px_receive(1, buf, limit, &count) == DEADLINE);
    CHECK(waited == 777 && attempts == 1 && !count);
    ticks = limit * 10 - 10;
    CHECK(wait_for(1, CONNECTING, limit) == DEADLINE);
    attempts = 0;
    ticks = limit * 10 - 10;
    CHECK(px_accept(1, limit, &peer, &cleanup) == DEADLINE && attempts == 1);
    attempts = 0;
    ticks = (limit - 1000123) * 10;
    wake = limit * 10 - 10;
    CHECK(px_send(1, buf, limit, &count) == 0);
    CHECK(waited == 1000123 && attempts == 2 && count == 1);
    fail_cleanup = fail_config = 1;
    CHECK(px_start(&cleanup) == WSAVERNOTSUPPORTED && cleanup == WSAENOBUFS);
    CHECK(px_open(host, 0, 1, 0, &peer, &cleanup) == WSAEINVAL);
    CHECK(cleanup == WSAENOBUFS && peer == 42);
    CHECK(px_accept(1, limit, &peer, &cleanup) == WSAEINVAL);
    CHECK(cleanup == WSAENOBUFS && peer == 1);
    fail_cleanup = 0;
    peer = 0;
    CHECK(px_open(host, 0, 1, 0, &peer, &cleanup) == WSAEINVAL);
    CHECK(!cleanup && !peer);
    return 0;
}

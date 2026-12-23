// Compile the production adapter with a controlled clock and Winsock calls.
// No hooks or runtime indirection in the shipped library.
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdint.h>
#include <string.h>

static int64_t ticks, wake, waited;
static int64_t fake_hz = 10000000;
static int attempts, short_wait, waits;

static int exceptional, pending_error, error_queries;
static int read_set, write_set, exception_set;
static int fail_select;

static int fail_with(int error);

static int fake_select(fd_set *rd, fd_set *wr, fd_set *ex, const struct timeval *tv) {
    ++waits;
    if (fail_select) return fail_with(WSAENETDOWN);
    read_set = rd && rd->fd_count == 1;
    write_set = wr && wr->fd_count == 1;
    exception_set = ex && ex->fd_count == 1;
    if (ex && (!exceptional || short_wait)) FD_ZERO(ex);
    waited = tv->tv_sec * 1000000LL + tv->tv_usec;
    if (short_wait) {
        if (rd) FD_ZERO(rd);
        if (wr) FD_ZERO(wr);
        short_wait = 0;
        ticks += 10;
        return 0;
    }
    ticks = wake;
    return 1;
}

static int fake_so_error(char *value) {
    ++error_queries;
    memcpy(value, &pending_error, sizeof pending_error);
    return 0;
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

// Exercise both documented InetPtonA failure modes without a provider change.
static int parse_error;
static int fake_pton(int family, const char *text, void *out) {
    if (parse_error) return fail_with(parse_error);
    return InetPtonA(family, text, out);
}

static const uint8_t scoped_ip[16] = {
    0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0
};
static int check_reply;

// Make the second call succeed and supply a scoped IPv6 source.
static int fake_recvfrom(SOCKADDR *addr, int *len) {
    if (*len < (int)sizeof(SOCKADDR_IN6)) return fail_with(WSAEFAULT);
    *len = sizeof(SOCKADDR_IN6);
    SOCKADDR_IN6 *v6 = (SOCKADDR_IN6 *)addr;
    v6->sin6_family = AF_INET6;
    v6->sin6_scope_id = 17;
    v6->sin6_port = htons(9000);
    memcpy(&v6->sin6_addr, scoped_ip, sizeof scoped_ip);
    return try_io();
}

static int fake_sendto(const char *data, int size, const SOCKADDR *addr, int len) {
    if (!check_reply) return try_io();
    // Check the actual SDK destination and binary slice on both attempts.
    if (!addr || len != sizeof(SOCKADDR_IN6) || addr->sa_family != AF_INET6)
        return fail_with(WSAEAFNOSUPPORT);
    const SOCKADDR_IN6 *v6 = (const SOCKADDR_IN6 *)addr;
    if (v6->sin6_scope_id != 17 || ntohs(v6->sin6_port) != 9000 ||
        memcmp(&v6->sin6_addr, scoped_ip, sizeof scoped_ip) ||
        !data || size != 4 || memcmp(data, "a\0bc", 4))
        return fail_with(WSAEINVAL);
    return try_io() == SOCKET_ERROR ? SOCKET_ERROR : size;
}

static int fake_connect(const SOCKADDR *addr, int len) {
    if (check_reply) {
        const SOCKADDR_IN6 *v6 = (const SOCKADDR_IN6 *)addr;
        if (len != sizeof *v6 || v6->sin6_family != AF_INET6 ||
            v6->sin6_scope_id != 17 || ntohs(v6->sin6_port) != 9000 ||
            memcmp(&v6->sin6_addr, scoped_ip, sizeof scoped_ip))
            return fail_with(WSAEINVAL);
    }
    return try_io();
}

#define WSAStartup(v,p) ((p)->wVersion = 1, 0)
#define WSACleanup() (fail_cleanup ? fail_with(WSAENOBUFS) : 0)
#define socket(a,k,p) ((SOCKET)42)
#define ioctlsocket(s,o,v) (fail_config ? fail_with(WSAEINVAL) : 0)
#define setsockopt(s,l,k,v,n) 0
#define closesocket(s) (fail_cleanup ? fail_with(WSAENOBUFS) : 0)
#define QueryPerformanceCounter(p) ((p)->QuadPart = ticks)
#define QueryPerformanceFrequency(p) ((p)->QuadPart = fake_hz)
#define select(n,r,w,e,t) fake_select(r,w,e,t)
#define getsockopt(s,l,k,v,n) fake_so_error(v)
#define send(s,p,n,f) try_io()
#define recv(s,p,n,f) try_io()
#define accept(s,a,n) ((SOCKET)try_io())
#define connect(s,a,n) fake_connect(a,n)
#undef InetPtonA
#define InetPtonA fake_pton
#include "../native/windows_common.c"
#include "../native/windows_tcp.c"
#define sendto(s,p,n,f,a,l) fake_sendto(p,n,a,l)
#define recvfrom(s,p,n,f,a,l) fake_recvfrom(a,l)
#include "../native/windows_udp.c"

#define CHECK(expr) do { if (!(expr)) return __LINE__; } while (0)

int32_t check_slice(bytes src, bytes dst, int32_t *count, uint64_t *token) {
    CHECK(src.len == 4 && dst.len == 4 && !memcmp(src.data, "test", 4));
    memcpy(dst.data, src.data, 4);
    *count = 4;
    *token = 0x1234567887654321ULL;
    return -1234;
}

static int parse_checks(void) {
    bytes valid[] = {{(uint8_t *)"127.0.0.1", 9}, {(uint8_t *)"::1", 3}};
    bytes invalid[] = {{(uint8_t *)"999.0.0.1", 9}, {(uint8_t *)":::", 3}};
    int errors[] = {WSAEAFNOSUPPORT, WSAEFAULT};
    for (int i = 0; i < 2; ++i) {
        uint8_t data[16];
        bytes ip = {data, sizeof data};
        int32_t family = 0, cleanup = 0;
        uint64_t raw = 0;
        parse_error = errors[i];
        CHECK(px_udp_endpoint(valid[i], ip, &family) == errors[i]);
        CHECK(px_udp_bind(valid[i], 0, &raw, &cleanup) == errors[i]);
        CHECK(px_open(valid[i], 0, 1, 0, &raw, &cleanup) == errors[i]);
        CHECK(!family && !raw && !cleanup);
        parse_error = 0;
        // Malformed input must never report a stale last error.
        WSASetLastError(errors[i]);
        CHECK(px_udp_endpoint(invalid[i], ip, &family) == INVALID_INPUT);
        CHECK(!px_udp_endpoint(valid[i], ip, &family) && family == (i ? 6 : 4));
    }
    return 0;
}

static int binary_connect_checks(void) {
    bytes ip = {(uint8_t *)scoped_ip, 16};
    uint64_t raw = 0;
    int32_t cleanup = 0;
    ticks = 10000;
    wake = ticks + 10000;
    check_reply = 1;
    attempts = waits = fail_config = 0;
    CHECK(px_connect_endpoint(ip, 6, 9000, 17, 1, &raw, &cleanup) == DEADLINE);
    CHECK(attempts == 1 && waits == 1 && !raw && !cleanup);
    attempts = 0;
    fail_cleanup = 1;
    pending_error = WSAECONNREFUSED;
    CHECK(px_connect_endpoint(ip, 6, 9000, 17, INT_MAX, &raw, &cleanup) == WSAECONNREFUSED);
    CHECK(attempts == 1 && waited == 2147483647000LL && raw == 42 && cleanup == WSAENOBUFS);
    fail_cleanup = check_reply = 0;
    return 0;
}

static int udp_checks(void) {
    uint8_t octets[16] = {0}, data[2] = {0};
    bytes ip = {octets, 16}, buf = {data, 1};
    bytes host = {(uint8_t *)"127.0.0.1", 9};
    int32_t family = 0, port = 0, count = 123, cleanup = 0;
    uint32_t scope = 0;
    uint64_t raw = 0;
    const int64_t limit = 9000000000LL;
    ticks = limit * 10;
    CHECK(udp_deadline(0) == 0 && udp_deadline(INT_MAX) == limit + 2147483647000LL);
    waits = attempts = 0;
    CHECK(send_until(1, ip, 4, 1, 0, buf, limit, &count) == DEADLINE);
    CHECK(receive_until(1, buf, limit, &count, ip, &family, &port, &scope) == DEADLINE);
    CHECK(!attempts && !count && !waits);

    CHECK(send_until(1, ip, 4, 1, 0, buf, 0, &count) == WSAEWOULDBLOCK);
    CHECK(attempts == 1 && !count && !waits);
    attempts = 0;
    CHECK(receive_until(1, buf, 0, &count, ip, &family, &port, &scope) == WSAEWOULDBLOCK);
    CHECK(attempts == 1 && !count && !waits && !family);

    // Short wait followed by late readiness, with just 777 us remaining.
    ticks -= 7780;
    wake = limit * 10;
    short_wait = 1;
    attempts = 0;
    CHECK(send_until(1, ip, 4, 1, 0, buf, limit, &count) == DEADLINE);
    CHECK(attempts == 1 && !count && waits == 2 && waited == 777);
    CHECK(!read_set && write_set && !exception_set);
    attempts = 0;
    ticks -= 10;
    CHECK(receive_until(1, buf, limit, &count, ip, &family, &port, &scope) == DEADLINE);
    CHECK(attempts == 1 && !count && !family && waited == 1);
    CHECK(read_set && !write_set && !exception_set);

    fail_select = 1;
    ticks -= 100;
    attempts = 0;
    CHECK(receive_until(1, buf, limit, &count, ip, &family, &port, &scope) == WSAENETDOWN);
    CHECK(attempts == 1 && !count && !family);
    attempts = 0;
    CHECK(send_until(1, ip, 4, 1, 0, buf, limit, &count) == WSAENETDOWN);
    CHECK(attempts == 1 && !count);
    fail_select = 0;
    wake = limit * 10 - 10;
    ticks = (limit - 1000123) * 10;
    attempts = 0;
    CHECK(!receive_until(1, buf, limit, &count, ip, &family, &port, &scope));
    CHECK(attempts == 2 && count == 1 && family == 6 && port == 9000);
    CHECK(scope == 17 && !memcmp(octets, scoped_ip, 16) && waited == 1000123);
    uint8_t payload[] = {'!', 'a', 0, 'b', 'c', '?'};
    bytes reply = {payload + 1, 4};
    attempts = 0;
    check_reply = 1;
    CHECK(!send_until(1, ip, family, port, scope, reply, limit, &count));
    CHECK(attempts == 2 && count == 4 && waited == 1);
    check_reply = 0;
    attempts = 0;
    ticks = limit * 10;
    wake = (limit + 1000) * 10;
    CHECK(px_udp_receive(1, buf, 1, &count, ip, &family, &port, &scope) == DEADLINE);
    CHECK(attempts == 1 && !count && waited == 1000);
    attempts = 0;
    wake = ticks + 10;
    CHECK(!px_udp_send(1, ip, 6, port, scope, buf, INT_MAX, &count));
    CHECK(attempts == 2 && count == 1 && waited == 2147483647000LL);
    buf.len = 2;
    CHECK(send_until(1, ip, 6, port, scope, buf, 0, &count) == UDP_SHORT_SEND);
    CHECK(attempts == 3 && count == 1);
    buf.len = (int64_t)INT_MAX + 1;
    CHECK(send_until(1, ip, 6, port, scope, buf, 0, &count) == WSAEMSGSIZE);
    CHECK(attempts == 3 && !count);

    fail_config = fail_cleanup = 1;
    CHECK(px_udp_bind(host, 0, &raw, &cleanup) == WSAEINVAL);
    CHECK(raw == 42 && cleanup == WSAENOBUFS);
    fail_cleanup = 0;
    raw = 0;
    CHECK(px_udp_bind(host, 0, &raw, &cleanup) == WSAEINVAL);
    CHECK(!raw && !cleanup);
    return 0;
}

int32_t native_checks(void) {
    int line = parse_checks();
    if (line) return line;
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

    // A failed readiness wait returns its error without retrying recv.
    int last_error = WSAGetLastError();
    ticks -= 10;
    fail_select = 1;
    int32_t receive_error = px_receive(1, buf, limit, &count);
    int receive_attempts = attempts;
    fail_select = 0;
    ticks = limit * 10;
    attempts = 0;
    WSASetLastError(last_error);
    CHECK(receive_error == WSAENETDOWN && count == 0 && receive_attempts == 1);

    // 777 us left when the socket blocks. Late readiness cannot start I/O.
    ticks -= 7780;
    short_wait = 1;
    wake = limit * 10 + 10;
    CHECK(px_receive(1, buf, limit, &count) == DEADLINE);
    CHECK(waited == 777 && attempts == 1 && !count);
    CHECK(read_set && !write_set && !exception_set);

    // Exceptional readiness and SO_ERROR are interpreted only by TCP.
    ticks = limit * 10 - 10;
    CHECK(wait_for_connect(1, limit) == DEADLINE && error_queries == 0);
    CHECK(!read_set && write_set && exception_set);
    ticks = wake = limit * 10 - 100;
    CHECK(wait_for_connect(1, limit) == 0 && error_queries == 1);
    exceptional = short_wait = 1;
    wake = limit * 10 - 50;
    CHECK(wait_for_connect(1, limit) == WSAECONNABORTED);
    CHECK(!read_set && write_set && exception_set);
    pending_error = WSAECONNREFUSED;
    CHECK(wait_for_connect(1, limit) == WSAECONNREFUSED && error_queries == 3);

    wake = limit * 10 + 10;
    attempts = 0;
    ticks = limit * 10 - 10;
    CHECK(px_accept(1, limit, &peer, &cleanup) == DEADLINE && attempts == 1);
    CHECK(read_set && !write_set && !exception_set);
    attempts = 0;
    ticks = (limit - 1000123) * 10;
    wake = limit * 10 - 10;
    CHECK(px_send(1, buf, limit, &count) == 0);
    CHECK(waited == 1000123 && attempts == 2 && count == 1);
    CHECK(!read_set && write_set && !exception_set);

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
    line = binary_connect_checks();
    if (line) return line;
    return udp_checks();
}

// This executable has its own driver. Inject only selected failed calls,
// passing successful cases through the real Windows provider.
#include "../native/windows_common.c"

static int fail_send;
static int fail_close, fail_cleanup, fail_dequeue, fail_port, fail_receive;
static int close_once(SOCKET s) {
    if (fail_close) { fail_close = 0; return WSAENETDOWN; }
    return px_close(s);
}
static int cleanup_once(void) {
    if (fail_cleanup) { fail_cleanup = 0; return WSASYSNOTREADY; }
    return px_stop();
}
static HANDLE associate(HANDLE file, HANDLE port, ULONG_PTR key, DWORD concurrency) {
    if (fail_port) { fail_port = 0; SetLastError(ERROR_ACCESS_DENIED); return NULL; }
    return CreateIoCompletionPort(file, port, key, concurrency);
}
static BOOL dequeue(HANDLE port, OVERLAPPED_ENTRY *entries, ULONG limit, ULONG *n, DWORD ms, BOOL alertable) {
    if (fail_dequeue) { fail_dequeue = 0; SetLastError(WAIT_TIMEOUT); return FALSE; }
    return GetQueuedCompletionStatusEx(port, entries, limit, n, ms, alertable);
}
static int post_receive(SOCKET s, WSABUF *buf, DWORD n, DWORD *count, DWORD *flags,
                        SOCKADDR *addr, int *size, OVERLAPPED *ov, LPWSAOVERLAPPED_COMPLETION_ROUTINE cb) {
    if (fail_receive) { fail_receive = 0; WSASetLastError(WSAENOBUFS); return SOCKET_ERROR; }
    return WSARecvFrom(s, buf, n, count, flags, addr, size, ov, cb);
}

static int post_send(SOCKET s, WSABUF *buf, DWORD n, DWORD *count, DWORD flags,
                     const SOCKADDR *addr, int size, OVERLAPPED *ov, LPWSAOVERLAPPED_COMPLETION_ROUTINE cb) {
    if (fail_send) { fail_send = 0; WSASetLastError(WSAENOBUFS); return SOCKET_ERROR; }
    return WSASendTo(s, buf, n, count, flags, addr, size, ov, cb);
}

#define WSASendTo post_send
#define px_close close_once
#define px_stop cleanup_once
#define CreateIoCompletionPort associate
#define GetQueuedCompletionStatusEx dequeue
#define WSARecvFrom post_receive
#include "../native/windows_iocp.c"

#define CHECK(expr) do { if (!(expr)) return __LINE__; } while (0)

int32_t iocp_checks(void) {
    int64_t id, socket, token;
    int32_t port, count;
    bytes host = {(uint8_t *)"127.0.0.1", 9};
    completion results[2];
    completions dst = {results, 2};

    fail_port = fail_cleanup = 1;
    CHECK(px_io_start(8, &id) == ERROR_ACCESS_DENIED && id);
    CHECK(px_io_cleanup(id) == WSASYSNOTREADY && px_io_stop(id, 0) == 0);
    CHECK(px_io_start(8, &id) == 0);
    fail_port = fail_close = 1;
    CHECK(px_io_bind(id, host, 0, &socket, &port) == ERROR_ACCESS_DENIED);
    CHECK(!socket && !port && px_io_cleanup(id) == WSAENETDOWN);
    CHECK(px_io_bind(id, host, 0, &socket, &port) == STATE && px_io_stop(id, 0) == 0);

    CHECK(px_io_start(8, &id) == 0 && px_io_bind(id, host, 0, &socket, &port) == 0);
    fail_receive = 1;
    CHECK(px_io_receive(id, socket, &token) == WSAENOBUFS && !token);
    CHECK(owner->first == 0 && !owner->pending);
    CHECK(px_io_receive(id, socket, &token) == 0);
    fail_close = 1;
    CHECK(px_io_stop(id, 0) == WSAENETDOWN && owner->pending == 1);
    CHECK(px_io_receive(id, socket, &token) == STATE);
    fail_dequeue = 1;
    CHECK(px_io_stop(id, 0) == DEADLINE && owner->pending == 1);
    CHECK(px_io_poll(id, dst, 0, &count) == STATE && !count);
    fail_cleanup = 1;
    CHECK(px_io_stop(id, 2000) == WSASYSNOTREADY && !owner->port && !owner->pending);
    CHECK(px_io_stop(id, 0) == 0 && !owner);

    // A truncated receive is a failed operation in a successful dequeue.
    CHECK(px_io_start(8, &id) == 0 && px_io_bind(id, host, 0, &socket, &port) == 0);
    SOCKET sender = WSASocketW(AF_INET, SOCK_DGRAM, IPPROTO_UDP, NULL, 0, WSA_FLAG_OVERLAPPED);
    CHECK(sender != INVALID_SOCKET);
    SOCKADDR_STORAGE addr;
    int len;
    CHECK(px_parse_address(host, port, &addr, &len) == 0);
    CHECK(px_io_receive(id, socket, &token) == 0);
    CHECK(sendto(sender, "oversized", 9, 0, (SOCKADDR *)&addr, len) == 9);
    CHECK(px_io_poll(id, dst, 2000, &count) == 0 && count == 1);
    CHECK(results[0].request == token && results[0].status == WSAEMSGSIZE && !results[0].count);
    bytes empty = {NULL, 0};
    CHECK(px_io_take(id, token, empty, 1) == CLOSED);

    // Exact-fit and short destinations end at a protected page.
    SYSTEM_INFO info;
    GetSystemInfo(&info);
    size_t page = info.dwPageSize;
    uint8_t *mem = VirtualAlloc(NULL, 2 * page, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    DWORD old;
    CHECK(mem && VirtualProtect(mem + page, page, PAGE_NOACCESS, &old));
    for (int i = 0; i < 128; ++i) {
        int n = 1 + i % 8;
        CHECK(px_io_receive(id, socket, &token) == 0);
        CHECK(sendto(sender, "12345678", n, 0, (SOCKADDR *)&addr, len) == n);
        CHECK(px_io_poll(id, dst, 2000, &count) == 0 && count == 1);
        CHECK(results[0].request == token && results[0].count == n && !results[0].status);
        // A rejected native reply must leave the receive token usable.
        fail_send = 1;
        int64_t sent;
        CHECK(px_io_reply(id, token, &sent) == WSAENOBUFS && !sent);
        bytes short_dst = {mem + page - (n - 1), n - 1};
        bytes exact = {mem + page - n, n};
        CHECK(px_io_take(id, token, short_dst, 0) == FULL);
        CHECK(px_io_take(id, token, exact, 0) == 0 && !memcmp(exact.data, "12345678", n));
    }
    // Race a real delivery against retirement before dequeuing.
    CHECK(px_io_receive(id, socket, &token) == 0);
    CHECK(sendto(sender, "x", 1, 0, (SOCKADDR *)&addr, len) == 1);
    CHECK(px_io_retire(id, socket) == 0);
    CHECK(px_io_poll(id, dst, 2000, &count) == 0 && count == 1);
    CHECK(results[0].request == token && results[0].status == CLOSED);
    CHECK(VirtualFree(mem, 0, MEM_RELEASE) && !closesocket(sender));
    CHECK(px_io_stop(id, 2000) == 0);
    return 0;
}

#ifdef PIXY_STANDALONE
int main(void) { return iocp_checks(); }
#endif

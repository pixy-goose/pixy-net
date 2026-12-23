#include "../native/windows_dns.h"

// Single-threaded benchmark only. Capture one real localhost answer per
// filter, outside the timers. Both replay paths borrow this same list.
static ADDRINFOW *snapshot;
static int64_t replays;

static __declspec(noinline) int replay_lookup(PCWSTR name, PCWSTR service,
                                              const ADDRINFOW *hints, ADDRINFOW **head) {
    (void)name;
    (void)service;
    (void)hints;
    ++replays;
    *head = snapshot;
    return 0;
}

static int native_family(int filter) {
    return filter == 4 ? AF_INET : filter == 6 ? AF_INET6 : AF_UNSPEC;
}

// Independent native C baseline for successful queries. Fail a trial on
// a missing, malformed, unexpected or oversized answer.
static int64_t materialize(const ADDRINFOW *head, int family, int port, px_endpoints dst) {
    int64_t n = 0;
    for (const ADDRINFOW *p = head; p; p = p->ai_next) {
        if (family != AF_UNSPEC && p->ai_family != family) continue;
        if (p->ai_family != AF_INET && p->ai_family != AF_INET6) continue;
        if (n >= dst.len || !p->ai_addr) return -1;
        px_endpoint *peer = &dst.data[n++];
        if (p->ai_family == AF_INET) {
            const SOCKADDR_IN *v4 = (const SOCKADDR_IN *)p->ai_addr;
            if (p->ai_addrlen < sizeof *v4 || v4->sin_family != AF_INET) return -1;
            peer->family = 4;
            memcpy(peer->ip, &v4->sin_addr, 4);
            memset(peer->ip + 4, 0, 12);
            peer->scope = 0;
        } else {
            const SOCKADDR_IN6 *v6 = (const SOCKADDR_IN6 *)p->ai_addr;
            if (p->ai_addrlen < sizeof *v6 || v6->sin6_family != AF_INET6) return -1;
            peer->family = 6;
            memcpy(peer->ip, &v6->sin6_addr, 16);
            peer->scope = v6->sin6_scope_id;
        }
        peer->port = port;
    }
    return n;
}

int64_t dns_prepare(int32_t filter, px_endpoints dst) {
    ADDRINFOW hints = {0};
    hints.ai_family = native_family(filter);
    replays = 0;
    if (snapshot) return -1;
    ADDRINFOW *head = NULL;
    int err = GetAddrInfoW(L"localhost", NULL, &hints, &head);
    int64_t count = err ? -err : materialize(head, hints.ai_family, 443, dst);
    if (count <= 0) {
        if (head) FreeAddrInfoW(head);
        return count;
    }
    snapshot = head;
    return count;
}

int64_t dns_finish(void) {
    if (snapshot) FreeAddrInfoW(snapshot);
    snapshot = NULL;
    return replays;
}

// Time just lookup and release, with an already converted host and hints.
int64_t dns_os(int32_t filter, int64_t rounds) {
    ADDRINFOW hints = {0};
    hints.ai_family = native_family(filter);
    int64_t start = px_now();
    for (int64_t i = 0; i < rounds; ++i) {
        ADDRINFOW *head = NULL;
        int err = GetAddrInfoW(L"localhost", NULL, &hints, &head);
        if (!head) return -1;
        FreeAddrInfoW(head);
        if (err) return -1;
    }
    return px_now() - start;
}

int64_t dns_c(bytes host, int32_t filter, int32_t port, px_endpoints expected,
              int64_t rounds, int32_t replay) {
    px_endpoint peers[16];
    px_endpoints dst = {peers, 16};
    int64_t start = px_now();
    for (int64_t i = 0; i < rounds; ++i) {
        WCHAR name[255];
        if (host.len <= 0 || host.len >= 255 || memchr(host.data, 0, (size_t)host.len) ||
            port <= 0 || port > 65535) return -1;
        int len = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)host.data,
                                      (int)host.len, name, 254);
        if (!len) return -1;
        name[len] = 0;
        ADDRINFOW hints = {0}, *head = NULL;
        hints.ai_family = native_family(filter);
        int err = replay ? replay_lookup(name, NULL, &hints, &head)
                         : GetAddrInfoW(name, NULL, &hints, &head);
        int64_t n = err ? -1 : materialize(head, hints.ai_family, port, dst);
        if (!replay && head) FreeAddrInfoW(head);
        if (n != expected.len || memcmp(peers, expected.data, (size_t)n * sizeof *peers))
            return -1;
    }
    return px_now() - start;
}

// Only the replay executable redirects Goose's px_resolve call to this
// copy of the adapter. Keep UTF-8 conversion and all output handling.
#define px_resolve px_replay
#undef GetAddrInfoW
#undef FreeAddrInfoW
#define GetAddrInfoW replay_lookup
#define FreeAddrInfoW(head) ((void)0)
#include "../native/windows_dns.c"

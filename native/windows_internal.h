#ifndef PIXY_WINDOWS_INTERNAL_H
#define PIXY_WINDOWS_INTERNAL_H

// Windows x64 adapter. Pointers into Goose are borrowed for one call only.
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdint.h>
#include <limits.h>
#include <stddef.h>
#include <assert.h>
#include <string.h>

#if !defined(_WIN64) || !(defined(_M_X64) || defined(__x86_64__))
#error PIXY Net requires Windows x64
#endif

// Goose v2026.6 byte slice ABI. Negative statuses match pixy_net.goose.
typedef struct { uint8_t *data; int64_t len; } bytes;
static_assert(sizeof(SOCKET) == 8 && sizeof(int) == 4, "Winsock scalars");
static_assert(sizeof(bytes) == 16 && offsetof(bytes, data) == 0 &&
              offsetof(bytes, len) == 8, "Goose byte slice");
static_assert(sizeof(WSADATA) == 408 && sizeof(SOCKADDR_IN) == 16 &&
              offsetof(SOCKADDR_IN, sin_port) == 2 &&
              offsetof(SOCKADDR_IN, sin_addr) == 4, "direct binding layout");
static_assert(sizeof(SOCKADDR_IN6) == 28 && offsetof(SOCKADDR_IN6, sin6_addr) == 8,
              "IPv6 address layout");
enum { INVALID_INPUT = -1, DEADLINE = -2 };

static int32_t px_status(int result) {
    return result == SOCKET_ERROR ? WSAGetLastError() : 0;
}

// Goose packs even nested arrays. A caller can lend a slice inside a struct
// whose leading field is a single byte.
#pragma pack(push, 1)
typedef struct {
    uint8_t ip[16];
    int32_t family;
    int32_t port;
    uint32_t scope;
} px_endpoint;
#pragma pack(pop)

typedef struct { px_endpoint *data; int64_t len; } px_endpoints;
static_assert(sizeof(px_endpoint) == 28 && offsetof(px_endpoint, ip) == 0 &&
              offsetof(px_endpoint, family) == 16 && offsetof(px_endpoint, port) == 20 &&
              offsetof(px_endpoint, scope) == 24, "Goose endpoint stride and fields");
static_assert(sizeof(px_endpoints) == 16 && offsetof(px_endpoints, len) == 8,
              "Goose endpoint slice");

// Public endpoints use network-order octets and host-order scalars. Shared by
// synchronous and overlapped datagram operations.
static inline int px_unpack_peer(const SOCKADDR_STORAGE *src, bytes ip, int32_t *family,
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

int32_t px_start(int32_t *cleanup);
int32_t px_stop(void);
int32_t px_close(uint64_t s);
int64_t px_ticket(void);
int64_t px_now(void);
int px_complete_open(SOCKET s, int err, uint64_t *out, int32_t *cleanup);

int px_parse_address(bytes host, int port, SOCKADDR_STORAGE *address, int *size);
// TCP connect and UDP send use the same validated binary destination.
static inline int px_pack_peer(bytes ip, int32_t family, int32_t port, uint32_t scope,
                               SOCKADDR_INET *addr, int *len) {
    if (ip.len != 16 || port < 1 || port > 65535) return INVALID_INPUT;
    memset(addr, 0, sizeof *addr);
    if (family == 4 && !scope) {
        addr->Ipv4.sin_family = AF_INET;
        addr->Ipv4.sin_port = htons((u_short)port);
        memcpy(&addr->Ipv4.sin_addr, ip.data, 4);
        *len = sizeof addr->Ipv4;
    } else if (family == 6) {
        addr->Ipv6.sin6_family = AF_INET6;
        addr->Ipv6.sin6_port = htons((u_short)port);
        addr->Ipv6.sin6_scope_id = scope;
        memcpy(&addr->Ipv6.sin6_addr, ip.data, 16);
        *len = sizeof addr->Ipv6;
    } else {
        return INVALID_INPUT;
    }
    return 0;
}

int32_t px_port(uint64_t s, int32_t *port);
int px_nonblocking(SOCKET s);
int px_exclusive(SOCKET s);

enum px_interest { PX_READABLE, PX_WRITABLE };
// Supply an exception set only when the caller needs exceptional readiness.
int px_wait(SOCKET s, enum px_interest interest, int64_t deadline, fd_set *exceptions);

#endif

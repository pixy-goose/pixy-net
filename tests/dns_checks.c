// Exercise the actual adapter with a deterministic provider. No resolver
// calls, network setup or hooks in production code.
#include "../native/windows_dns.h"
#include <wchar.h>

static ADDRINFOW *answer;
static int resolver_error, calls, frees, wrong_head, hint;
static const WCHAR *expected_name;

static int lookup(PCWSTR name, PCWSTR service, const ADDRINFOW *hints, ADDRINFOW **out) {
    ++calls;
    if (service || wcscmp(name, expected_name) || hints->ai_family != hint ||
        hints->ai_socktype || hints->ai_protocol || hints->ai_flags ||
        hints->ai_addr || hints->ai_addrlen || hints->ai_canonname || hints->ai_next)
        return WSAEINVAL;
    *out = answer;
    WSASetLastError(WSAECONNRESET);
    return resolver_error;
}

static void release(ADDRINFOW *head) {
    ++frees;
    if (head != answer) ++wrong_head;
    WSASetLastError(WSAEACCES);
}

#define GetAddrInfoW lookup
#define FreeAddrInfoW release
#include "../native/windows_dns.c"

#define CHECK(expr) do { if (!(expr)) return __LINE__; } while (0)

static int expect(bytes host, int family, px_endpoints dst, int result, int64_t size) {
    hint = family == 4 ? AF_INET : family == 6 ? AF_INET6 : AF_UNSPEC;
    calls = frees = wrong_head = 0;
    int64_t count = -1;
    int code = px_resolve(host, 65535, family, dst, &count);
    return code == result && count == size && calls == 1 &&
           frees == (answer != NULL) && !wrong_head;
}

// Put both buffers immediately before inaccessible pages. An extra read
// for a terminator or write beyond the result slice faults the process.
static int guard_checks(uint8_t *memory, size_t page) {
    DWORD old;
    CHECK(VirtualProtect(memory + page, page, PAGE_NOACCESS, &old));
    CHECK(VirtualProtect(memory + 3 * page, page, PAGE_NOACCESS, &old));
    uint8_t *end = memory + page;
    px_endpoint *limit = (px_endpoint *)(memory + 3 * page);
    WCHAR name[255];
    expected_name = name;
    for (int i = 1; i <= 254; ++i) {
        end[-i] = 'a';
        name[i - 1] = L'a';
        name[i] = 0;
        bytes host = {end - i, i};
        px_endpoints exact = {limit - 3, 3}, small = {limit - 2, 2};
        CHECK(expect(host, 0, exact, 0, 3));
        CHECK(expect(host, 0, small, PX_NO_SPACE, 3));
    }
    return 0;
}

int32_t dns_checks(void) {
    const uint8_t ipv6[16] = {0xfe, 0x80, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14};
    const uint8_t ipv4[16] = {192, 0, 2, 9};
    SOCKADDR_IN6 v6 = {0};
    v6.sin6_family = AF_INET6;
    v6.sin6_scope_id = 0xf0000001;
    memcpy(&v6.sin6_addr, ipv6, 16);
    SOCKADDR_IN v4 = {0};
    v4.sin_family = AF_INET;
    memcpy(&v4.sin_addr, ipv4, 4);
    ADDRINFOW nodes[4] = {0};
    nodes[0].ai_family = AF_INET6;
    nodes[0].ai_addr = (SOCKADDR *)&v6;
    nodes[0].ai_addrlen = sizeof v6;
    nodes[1].ai_family = AF_UNIX;
    nodes[2].ai_family = AF_INET;
    nodes[2].ai_addr = (SOCKADDR *)&v4;
    nodes[2].ai_addrlen = sizeof v4;
    nodes[3] = nodes[0]; // Preserve duplicates in resolver order.
    for (int i = 0; i < 3; ++i) nodes[i].ai_next = &nodes[i + 1];
    bytes host = {(uint8_t *)"a\xc3\xa9", 3};
    expected_name = L"a\x00e9";
    px_endpoint peers[5], saved[5];
    memset(peers, 0xa5, sizeof peers);
    memcpy(saved, peers, sizeof saved);
    px_endpoints dst = {peers + 1, 3};
    int64_t count = -1;
    bytes huge = {host.data, INT64_MAX};
    px_endpoints invalid = {NULL, 1};
    CHECK(px_resolve(huge, 1, 0, dst, &count) == INVALID_INPUT && count == 0);
    CHECK(px_resolve(host, 1, 0, invalid, &count) == INVALID_INPUT);
    invalid.len = -1;
    CHECK(px_resolve(host, 1, 0, invalid, &count) == INVALID_INPUT);
    CHECK(px_resolve(host, 1, -1, dst, &count) == INVALID_INPUT && !calls);

    answer = NULL;
    CHECK(expect(host, 0, dst, PX_NO_ADDRESS, 0));
    int errors[] = {WSAHOST_NOT_FOUND, WSATRY_AGAIN, WSANO_RECOVERY, WSANO_DATA,
                    WSA_NOT_ENOUGH_MEMORY, WSANOTINITIALISED, WSAEAFNOSUPPORT};
    for (int i = 0; i < sizeof errors / sizeof *errors; ++i) {
        resolver_error = errors[i];
        CHECK(expect(host, 0, dst, resolver_error, 0));
    }
    answer = nodes;
    CHECK(expect(host, 0, dst, resolver_error, 0)); // Error with a partial allocation.
    resolver_error = 0;
    px_endpoints empty = {NULL, 0}, small = {peers + 1, 2};
    CHECK(expect(host, 0, empty, PX_NO_SPACE, 3));
    CHECK(expect(host, 0, small, PX_NO_SPACE, 3));
    nodes[3].ai_addrlen--;
    CHECK(expect(host, 0, dst, PX_BAD_RESULT, 0));
    nodes[3].ai_addrlen++;
    nodes[3].ai_addr = NULL;
    CHECK(expect(host, 0, dst, PX_BAD_RESULT, 0));
    nodes[3].ai_addr = (SOCKADDR *)&v4;
    CHECK(expect(host, 6, dst, PX_BAD_RESULT, 0));
    nodes[3].ai_addr = (SOCKADDR *)&v6;
    nodes[2].ai_addrlen--;
    CHECK(expect(host, 4, dst, PX_BAD_RESULT, 0));
    nodes[2].ai_addrlen++;
    answer = &nodes[3];
    CHECK(expect(host, 4, dst, PX_NO_ADDRESS, 0));
    CHECK(!memcmp(saved, peers, sizeof saved));

    answer = nodes;
    CHECK(expect(host, 0, dst, 0, 3));
    CHECK(!memcmp(peers, saved, sizeof *peers) && !memcmp(peers + 4, saved + 4, sizeof *peers));
    CHECK(peers[1].family == 6 && peers[1].scope == v6.sin6_scope_id && peers[1].port == 65535);
    CHECK(peers[2].family == 4 && !peers[2].scope && peers[2].port == 65535);
    CHECK(!memcmp(peers[1].ip, ipv6, 16) && !memcmp(peers[2].ip, ipv4, 16));
    CHECK(!memcmp(peers + 1, peers + 3, sizeof *peers));
    CHECK(expect(host, 4, dst, 0, 1) && !memcmp(peers + 1, peers + 2, sizeof *peers));
    CHECK(expect(host, 6, dst, 0, 2) && !memcmp(peers + 1, peers + 3, sizeof *peers));
    CHECK(!memcmp(peers + 2, peers + 3, sizeof *peers));

    SYSTEM_INFO info;
    GetSystemInfo(&info);
    uint8_t *memory = VirtualAlloc(NULL, 4 * info.dwPageSize, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    CHECK(memory);
    int failure = guard_checks(memory, info.dwPageSize);
    CHECK(VirtualFree(memory, 0, MEM_RELEASE));
    return failure;
}

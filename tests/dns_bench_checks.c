#include "../native/windows_dns.h"

static ADDRINFOW *answer;
static int lookup_error, releases, wrong_head;

static int capture(PCWSTR name, PCWSTR service, const ADDRINFOW *hints, ADDRINFOW **head) {
    (void)name;
    (void)service;
    (void)hints;
    *head = answer;
    return lookup_error;
}

static void release(ADDRINFOW *head) {
    ++releases;
    if (head != answer) ++wrong_head;
}

#define GetAddrInfoW capture
#define FreeAddrInfoW release
#include "../bench/dns_bench.c"
#undef GetAddrInfoW
#undef FreeAddrInfoW

#define CHECK(expr) do { if (!(expr)) return __LINE__; } while (0)

int32_t dns_bench_checks(void) {
    SOCKADDR_IN address = {0};
    address.sin_family = AF_INET;
    ADDRINFOW last = {0}, first = {0};
    last.ai_family = AF_INET;
    last.ai_addr = (SOCKADDR *)&address;
    last.ai_addrlen = sizeof address;
    first = last;
    first.ai_next = &last;
    answer = &first;
    releases = wrong_head = lookup_error = 0;

    px_endpoint peers[2];
    px_endpoints short_dst = {peers, 1}, dst = {peers, 2};
    CHECK(dns_prepare(0, short_dst) == -1);
    CHECK(releases == 1 && !wrong_head && !snapshot);
    dns_finish();
    CHECK(releases == 1);

    last.ai_addr = NULL;
    CHECK(dns_prepare(0, dst) == -1 && releases == 2 && !snapshot);
    last.ai_addr = (SOCKADDR *)&address;
    last.ai_addrlen--;
    CHECK(dns_prepare(0, dst) == -1 && releases == 3 && !snapshot);
    last.ai_addrlen++;
    address.sin_family = AF_INET6;
    CHECK(dns_prepare(0, dst) == -1 && releases == 4 && !snapshot);
    address.sin_family = AF_INET;

    CHECK(dns_prepare(6, dst) == 0 && releases == 5 && !snapshot);
    lookup_error = WSA_NOT_ENOUGH_MEMORY;
    CHECK(dns_prepare(0, dst) == -WSA_NOT_ENOUGH_MEMORY && releases == 6 && !snapshot);
    lookup_error = 0;

    CHECK(dns_prepare(0, dst) == 2 && releases == 6 && snapshot == answer);
    // Reject an overlapping capture without losing the active series' count.
    bytes host = {(uint8_t *)"localhost", 9};
    CHECK(dns_c(host, 0, 443, dst, 1, 1) >= 0);
    CHECK(dns_prepare(0, dst) == -1 && releases == 6 && snapshot == answer);
    CHECK(dns_finish() == 1);
    CHECK(releases == 7 && !wrong_head && !snapshot);
    answer = NULL;
    CHECK(dns_prepare(0, dst) == 0 && releases == 7 && !snapshot);
    return 0;
}

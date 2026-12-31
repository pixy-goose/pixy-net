// Standalone MSVC AddressSanitizer run. Include the controlled provider
// under a second symbol and link the live Windows adapter separately.
#include "../native/windows_dns.h"
#include <stdlib.h>
#define px_resolve px_fake_resolve
#include "dns_checks.c"
#undef px_resolve

int32_t dns_bench_checks(void);

int main(void) {
    int code = dns_checks();
    if (code) return code;
    code = dns_bench_checks();
    if (code) return code;
    int cleanup = 0;
    CHECK(!px_start(&cleanup));
    bytes host = {(uint8_t *)"localhost", 9};
    const int filters[] = {0, 4, 6};
    for (int i = 0; i < 1000; ++i) {
        int cap = i % 4;
        int family = filters[i % 3];
        px_endpoint *peers = cap ? malloc(cap * sizeof *peers) : NULL;
        CHECK(!cap || peers);
        px_endpoints dst = {peers, cap};
        int64_t n;
        int err = px_resolve(host, 123, family, dst, &n);
        CHECK(n > 0 && (n > cap ? err == PX_NO_SPACE : err == 0));
        if (!err) {
            for (int j = 0; j < n; ++j) {
                CHECK(peers[j].port == 123 && (!family || peers[j].family == family));
            }
        }
        free(peers);
    }
    return px_stop();
}

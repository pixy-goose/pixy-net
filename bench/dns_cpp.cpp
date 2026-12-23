// Compile the one-pass C baseline as C++ for the live control.
#include "dns_bench.c"

extern "C" __declspec(dllexport) int64_t dns_control(bytes host, int32_t family, int32_t port,
    px_endpoints expected, int64_t rounds) {
    return dns_c(host, family, port, expected, rounds, 0);
}

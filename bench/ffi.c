// Comparison only. Each variant crosses the Goose boundary once per API call.
#include <winsock2.h>
#include <stdint.h>

typedef char check_scratch[sizeof(WSADATA) <= 512 ? 1 : -1];
typedef char check_handle[sizeof(SOCKET) == sizeof(uint64_t) ? 1 : -1];

int32_t probe_start(void) {
    WSADATA info;
    return WSAStartup(MAKEWORD(2, 2), &info);
}
uint64_t probe_open(void) { return socket(AF_INET, SOCK_STREAM, IPPROTO_TCP); }
int32_t probe_close(uint64_t s) { return closesocket(s); }
uint16_t probe_swap(uint16_t x) { return htons(x); }
int32_t probe_stop(void) { return WSACleanup(); }

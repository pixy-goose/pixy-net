// Independent blocking Winsock client. No PIXY calls in the baseline.
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <windows.h>
#include <stdint.h>
#include <string.h>

static int64_t rounds(SOCKET s, const char *tx, char *rx, int len, int count) {
    LARGE_INTEGER start, end, hz;
    QueryPerformanceFrequency(&hz);
    QueryPerformanceCounter(&start);
    for (int i = 0; i < count; ++i) {
        for (int pos = 0; pos < len;) {
            int n = send(s, tx + pos, len - pos, 0);
            if (n <= 0) return -1;
            pos += n;
        }
        for (int pos = 0; pos < len;) {
            int n = recv(s, rx + pos, len - pos, 0);
            if (n <= 0) return -1;
            pos += n;
        }
    }
    QueryPerformanceCounter(&end);
    if (memcmp(tx, rx, len)) return -1;
    return (int64_t)((end.QuadPart - start.QuadPart) * 1e9 / hz.QuadPart);
}

int32_t px_baseline(int32_t port, int64_t *small, int64_t *large) {
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data)) return __LINE__;
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    int error = 0;
    int on = 1;
    DWORD timeout = 5000;
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons((u_short)port);
    char tx[65536], rx[65536];
    for (int i = 0; i < 65536; ++i) tx[i] = (char)(i * 17 + 1);
    if (s == INVALID_SOCKET ||
        setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (char *)&on, sizeof on) ||
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, (char *)&timeout, sizeof timeout) ||
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (char *)&timeout, sizeof timeout) ||
        connect(s, (SOCKADDR *)&addr, sizeof addr)) {
        error = __LINE__;
    } else if (rounds(s, tx, rx, 32, 256) < 0 ||
               (*small = rounds(s, tx, rx, 32, 5000)) < 0 ||
               rounds(s, tx, rx, 65536, 16) < 0 ||
               (*large = rounds(s, tx, rx, 65536, 512)) < 0 ||
               shutdown(s, SD_SEND)) {
        error = __LINE__;
    }
    if (s != INVALID_SOCKET && closesocket(s)) error = __LINE__;
    if (WSACleanup()) error = __LINE__;
    return error;
}

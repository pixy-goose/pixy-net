// Measure Winsock itself, without px_wait's deadline or retry loop.
// All three paths borrow the same idle, nonblocking UDP socket.
#include "../native/windows_internal.h"

int32_t px_bench_wait(uint64_t s, int32_t ms, int32_t mode) {
    int result;
    if (mode == 1) {
        fd_set readable;
        FD_ZERO(&readable);
        FD_SET(s, &readable);
        struct timeval tv = {ms / 1000, (ms % 1000) * 1000};
        result = select(0, &readable, NULL, NULL, &tv);
    } else {
        WSAPOLLFD item = {s, POLLRDNORM, 0};
        result = WSAPoll(&item, 1, ms);
    }
    if (result == SOCKET_ERROR) return WSAGetLastError();
    return result == 0 ? DEADLINE : 0;
}

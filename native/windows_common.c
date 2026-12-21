#include "windows_internal.h"

int32_t px_start(int32_t *cleanup) {
    *cleanup = 0;
    WSADATA data;
    int err = WSAStartup(MAKEWORD(2, 2), &data);
    if (err) return err;
    if (data.wVersion == MAKEWORD(2, 2)) return 0;
    if (WSACleanup() == SOCKET_ERROR) *cleanup = WSAGetLastError();
    return WSAVERNOTSUPPORTED;
}

int32_t px_stop(void) { return px_status(WSACleanup()); }
int32_t px_close(uint64_t s) { return px_status(closesocket(s)); }

// A recycled slot, even in a different runtime, must reject old tokens.
int64_t px_ticket(void) {
    static volatile LONG64 next;
    return InterlockedIncrement64(&next);
}

// Absolute microseconds. Split whole seconds before scaling long uptimes.
int64_t px_now(void) {
    LARGE_INTEGER clock, frequency;
    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&clock);
    int64_t ticks = clock.QuadPart, hz = frequency.QuadPart;
    if (hz == 10000000) return ticks / 10;
    return (ticks / hz) * 1000000 + (ticks % hz) * 1000000 / hz;
}

// Preserve the primary failure. If rollback failed, the owner must retain
// the handle for stop() even though no usable socket is returned to the caller.
int px_complete_open(SOCKET s, int err, uint64_t *out, int32_t *cleanup) {
    if (err) *cleanup = px_close(s);
    if (!err || *cleanup) *out = s;
    return err;
}

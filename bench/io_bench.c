#include "../native/windows_iocp.h"
#include <stdio.h>
#include <stdlib.h>

#define VERIFY(expr) do { if (!(expr)) return -2; } while (0)

// Also compiled as C++17. The C ABI and Windows implementation stay fixed.
int64_t io_c_batch(int64_t id, int64_t socket, int32_t port, int32_t size, int32_t depth,
                   int32_t rounds, int32_t corrupt, int64_t *calls) {
    VERIFY((size == 64 || size == 1200) && (depth == 1 || depth == 8));
    completion events[16];
    completions dst = {events, 16};
    int64_t requests[16];
    uint8_t tx[1200], rx[1200];
    memset(tx, 90, sizeof tx);
    px_endpoint peer = {{127, 0, 0, 1}, 4, port, 0};
    bytes ip = {peer.ip, 16}, src = {tx, size}, out = {rx, size};
    *calls = 0;
    int64_t start = px_now();
    for (int base = 0; base < rounds / depth; ++base) {
        uint8_t seen[8] = {0};
        for (int i = 0; i < depth; ++i)
            VERIFY(!px_io_receive(id, socket, &requests[i]));
        tx[0] = (uint8_t)base;
        tx[1] = (uint8_t)(base / 256);
        tx[2] = (uint8_t)(rounds / 256);
        for (int i = 0; i < depth; ++i) {
            tx[3] = (uint8_t)i;
            VERIFY(!px_io_send(id, socket, ip, 4, port, 0, src, &requests[depth + i]));
        }
        int left = 2 * depth;
        while (left) {
            int n;
            VERIFY(!px_io_poll(id, dst, 2000, &n) && n > 0 && n <= left && n <= 16);
            ++*calls;
            left -= n;
            for (int j = 0; j < n; ++j) {
                const completion *ev = events + j;
                VERIFY(ev->socket == socket && !ev->status && ev->count == size && ev->request);
                int offset = ev->kind == 1 ? 0 : depth;
                int k = offset;
                while (k < offset + depth && ev->request != requests[k]) ++k;
                VERIFY(k < offset + depth);
                requests[k] = 0;
                if (ev->kind == 2) continue;
                VERIFY(ev->kind == 1 && !memcmp(&ev->peer, &peer, sizeof peer));
                VERIFY(!px_io_take(id, ev->request, out, 0));
                if (corrupt && base == 0) rx[size - 1] = 0;
                VERIFY(rx[3] < depth && !seen[rx[3]]);
                seen[rx[3]] = 1;
                tx[3] = rx[3];
                if (memcmp(rx, tx, size)) return -1;
            }
        }
    }
    return px_now() - start;
}

#ifdef __cplusplus
int main(int argc, char **argv) {
    if (argc != 5) return 2;
    int size = atoi(argv[2]), depth = atoi(argv[3]);
    int64_t id, socket, calls = 0;
    int32_t port;
    bytes host = {(uint8_t *)"127.0.0.1", 9};
    if (px_io_start(1200, &id)) return 2;
    int64_t elapsed = -2;
    if (!px_io_bind(id, host, 0, &socket, &port) &&
        io_c_batch(id, socket, port, size, depth, 256, 0, &calls) > 0)
        elapsed = io_c_batch(id, socket, port, size, depth, 4096, !strcmp(argv[4], "bad"), &calls);
    if (px_io_stop(id, 2000)) return 2;
    if (elapsed == -1) { puts("corrupt payload"); return 1; }
    if (elapsed <= 0) return 2;
    printf("%lld,%lld\n", elapsed, calls);
}
#endif

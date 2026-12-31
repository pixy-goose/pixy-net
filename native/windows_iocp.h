#ifndef PIXY_WINDOWS_IOCP_H
#define PIXY_WINDOWS_IOCP_H

#ifdef __cplusplus
extern "C" {
#endif
#include "windows_internal.h"

#pragma pack(push, 1)
typedef struct {
    int64_t request, socket;
    int32_t kind, count, status;
    px_endpoint peer;
} completion;
#pragma pack(pop)
typedef struct { completion *data; int64_t len; } completions;
static_assert(sizeof(completion) == 56 && offsetof(completion, peer) == 28 &&
              sizeof(completions) == 16, "Goose completion ABI");

int32_t px_io_start(int32_t capacity, int64_t *id);
int32_t px_io_stop(int64_t id, int32_t ms);
int32_t px_io_cleanup(int64_t id);
int32_t px_io_bind(int64_t id, bytes host, int32_t port, int64_t *token, int32_t *bound);
int32_t px_io_retire(int64_t id, int64_t socket);
int32_t px_io_receive(int64_t id, int64_t socket, int64_t *token);
int32_t px_io_send(int64_t id, int64_t socket, bytes ip, int32_t family, int32_t port,
                   uint32_t scope, bytes src, int64_t *token);
int32_t px_io_reply(int64_t id, int64_t received, int64_t *token);
int32_t px_io_take(int64_t id, int64_t received, bytes dst, int32_t discard);
int32_t px_io_poll(int64_t id, completions dst, int32_t ms, int32_t *count);
#ifdef __cplusplus
}
#endif
#endif

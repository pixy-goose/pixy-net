#ifndef PIXY_WINDOWS_DNS_H
#define PIXY_WINDOWS_DNS_H

#include "windows_internal.h"

// Goose packs even nested arrays. A caller can lend a slice inside a struct
// whose leading field is a single byte.
#pragma pack(push, 1)
typedef struct {
    uint8_t ip[16];
    int32_t family;
    int32_t port;
    uint32_t scope;
} px_endpoint;
#pragma pack(pop)

typedef struct { px_endpoint *data; int64_t len; } px_endpoints;
static_assert(sizeof(px_endpoint) == 28 && offsetof(px_endpoint, ip) == 0 &&
              offsetof(px_endpoint, family) == 16 && offsetof(px_endpoint, port) == 20 &&
              offsetof(px_endpoint, scope) == 24, "Goose endpoint stride and fields");
static_assert(sizeof(px_endpoints) == 16 && offsetof(px_endpoints, len) == 8,
              "Goose endpoint slice");

enum { PX_NO_SPACE = -7, PX_NO_ADDRESS = -8, PX_BAD_RESULT = -9 };

int32_t px_resolve(bytes host, int32_t port, int32_t family, px_endpoints dst, int64_t *count);

#endif

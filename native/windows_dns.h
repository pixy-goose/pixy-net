#ifndef PIXY_WINDOWS_DNS_H
#define PIXY_WINDOWS_DNS_H

#include "windows_internal.h"

enum { PX_NO_SPACE = -7, PX_NO_ADDRESS = -8, PX_BAD_RESULT = -9 };

int32_t px_resolve(bytes host, int32_t port, int32_t family, px_endpoints dst, int64_t *count);

#endif

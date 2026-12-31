#include "windows_dns.h"

static int selected(int family, int filter) {
    return (family == AF_INET || family == AF_INET6) &&
           (filter == AF_UNSPEC || filter == family);
}

// Validate the complete answer before touching caller memory. A second
// walk of the same list avoids both staging storage and a second lookup.
static int copy_results(const ADDRINFOW *head, int filter, int32_t port,
                        px_endpoints dst, int64_t *count) {
    int64_t needed = 0;
    for (const ADDRINFOW *p = head; p; p = p->ai_next) {
        if (!selected(p->ai_family, filter)) continue;
        size_t min_len = p->ai_family == AF_INET ? sizeof(SOCKADDR_IN) : sizeof(SOCKADDR_IN6);
        if (!p->ai_addr || p->ai_addrlen < min_len || p->ai_addr->sa_family != p->ai_family)
            return PX_BAD_RESULT;
        ++needed;
    }
    if (!needed) return PX_NO_ADDRESS;
    *count = needed;
    if (needed > dst.len) return PX_NO_SPACE;

    px_endpoint *out = dst.data;
    for (const ADDRINFOW *p = head; p; p = p->ai_next) {
        if (!selected(p->ai_family, filter)) continue;
        if (p->ai_family == AF_INET) {
            const SOCKADDR_IN *v4 = (const SOCKADDR_IN *)p->ai_addr;
            memcpy(out->ip, &v4->sin_addr, 4);
            memset(out->ip + 4, 0, 12);
            out->family = 4;
            out->scope = 0;
        } else {
            const SOCKADDR_IN6 *v6 = (const SOCKADDR_IN6 *)p->ai_addr;
            memcpy(out->ip, &v6->sin6_addr, 16);
            out->family = 6;
            out->scope = v6->sin6_scope_id;
        }
        out->port = port;
        ++out;
    }
    return 0;
}

int32_t px_resolve(bytes host, int32_t port, int32_t family, px_endpoints dst, int64_t *count) {
    *count = 0;
    WCHAR name[255];
    if (host.len <= 0 || host.len >= 255 || !host.data ||
        dst.len < 0 || (dst.len && !dst.data) || port < 1 || port > 65535 ||
        memchr(host.data, 0, (size_t)host.len)) return INVALID_INPUT;
    ADDRINFOW hints = {0};
    switch (family) {
        case 0: hints.ai_family = AF_UNSPEC; break;
        case 4: hints.ai_family = AF_INET; break;
        case 6: hints.ai_family = AF_INET6; break;
        default: return INVALID_INPUT;
    }
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)host.data,
                                     (int)host.len, name, 254);
    if (!length) return (int)GetLastError();
    name[length] = 0;

    // The service is already a validated integer. Keep protocol selection
    // with the caller, and return the resolver's own error, even if stale
    // thread-local Winsock state says something different.
    ADDRINFOW *head = NULL;
    int status = GetAddrInfoW(name, NULL, &hints, &head);
    if (!status) status = copy_results(head, hints.ai_family, port, dst, count);
    if (head) FreeAddrInfoW(head);
    return status;
}

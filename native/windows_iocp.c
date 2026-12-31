// Thread-affine Windows completion driver. The port is private. Each packet
// carries the address of one stable request in this owner's allocation.
#include "windows_internal.h"
#include <stdlib.h>

enum { SOCKETS = 16, REQUESTS = 64, BATCH = 32 };
enum { CLOSED = -4, STATE = -5, SHORT_SEND = -6, FULL = -7 };
enum { RX = 1, TX = 2, READY = 3 };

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

typedef struct { SOCKET raw; int64_t id; } channel;
typedef struct {
    OVERLAPPED ov;
    WSABUF buf;
    SOCKADDR_STORAGE address;
    int addrlen;
    DWORD flags;
    int64_t id, socket;
    int state, next;
} request;
typedef struct {
    HANDLE port;
    int64_t id;
    int capacity, first, pending, closing, cleanup;
    channel sockets[SOCKETS];
    request slots[REQUESTS];
    // Payload bytes follow this header. No Goose pointers escape a call.
} driver;

static __declspec(thread) driver *owner;

static driver *active(int64_t id) {
    return owner && owner->id == id && !owner->closing ? owner : NULL;
}

static channel *lookup(driver *d, int64_t id) {
    channel *s = &d->sockets[id & (SOCKETS - 1)];
    return id && s->id == id ? s : NULL;
}

static request *ready(driver *d, int64_t id) {
    request *r = &d->slots[id & (REQUESTS - 1)];
    return r->state == READY && r->id == id ? r : NULL;
}

static void recycle(driver *d, request *r) {
    r->state = 0;
    r->next = d->first;
    d->first = (int)(r - d->slots);
}

int32_t px_io_cleanup(int64_t id) {
    return owner && owner->id == id ? owner->cleanup : STATE;
}

// Closing never releases the storage of an outstanding request. Drain
// without interpreting results during shutdown, even on a retry.
int32_t px_io_stop(int64_t id, int32_t ms) {
    driver *d = owner;
    if (!d || d->id != id) return STATE;
    if (ms < 0) return INVALID_INPUT;
    d->closing = 1;
    int err = 0;
    for (int i = 0; i < SOCKETS; ++i) {
        channel *s = &d->sockets[i];
        if (s->raw == INVALID_SOCKET) continue;
        int status = px_close(s->raw);
        if (!status) s->raw = INVALID_SOCKET;
        else if (!err) err = status;
    }
    if (err) return err;
    if (d->pending) {
        ULONGLONG start = GetTickCount64();
        while (d->pending) {
            OVERLAPPED_ENTRY entries[BATCH];
            ULONG n;
            ULONGLONG elapsed = GetTickCount64() - start;
            DWORD wait = elapsed >= (DWORD)ms ? 0 : (DWORD)ms - (DWORD)elapsed;
            if (!GetQueuedCompletionStatusEx(d->port, entries, BATCH, &n, wait, FALSE)) {
                DWORD status = GetLastError();
                return status == WAIT_TIMEOUT ? DEADLINE : (int)status;
            }
            d->pending -= (int)n;
        }
    }
    if (d->port && !CloseHandle(d->port)) return (int)GetLastError();
    d->port = NULL;
    err = px_stop();
    if (err) return err;
    owner = NULL;
    free(d);
    return 0;
}

int32_t px_io_start(int32_t capacity, int64_t *id) {
    *id = 0;
    if (owner) return STATE;
    if (capacity < 1 || capacity > 65535) return INVALID_INPUT;
    driver *d = calloc(1, sizeof *d + REQUESTS * (size_t)capacity);
    if (!d) return WSA_NOT_ENOUGH_MEMORY;
    for (int i = 0; i < SOCKETS; ++i) d->sockets[i].raw = INVALID_SOCKET;
    for (int i = 0; i < REQUESTS; ++i) {
        request *r = &d->slots[i];
        r->next = i + 1;
        r->buf.buf = (char *)(d + 1) + i * capacity;
    }
    d->capacity = capacity;
    int err = px_start(&d->cleanup);
    if (err && !d->cleanup) { free(d); return err; }
    owner = d;
    *id = d->id = px_ticket();
    if (!err) {
        d->port = CreateIoCompletionPort(INVALID_HANDLE_VALUE, NULL, 0, 1);
        if (d->port) return 0;
        err = (int)GetLastError();
        int cleanup = px_io_stop(*id, 0);
        if (!cleanup) { *id = 0; return err; }
        d->cleanup = cleanup;
    }
    d->closing = 1;
    return err;
}

int32_t px_io_bind(int64_t id, bytes host, int32_t port, int64_t *token, int32_t *bound) {
    *token = 0;
    *bound = 0;
    driver *d = active(id);
    if (!d) return STATE;
    if (port < 0 || port > 65535) return INVALID_INPUT;
    SOCKADDR_STORAGE addr;
    int len;
    int err = px_parse_address(host, port, &addr, &len);
    if (err) return err;
    int i = 0;
    while (i < SOCKETS && d->sockets[i].raw != INVALID_SOCKET) ++i;
    if (i == SOCKETS) return FULL;
    SOCKET raw = WSASocketW(addr.ss_family, SOCK_DGRAM, IPPROTO_UDP, NULL, 0, WSA_FLAG_OVERLAPPED);
    if (raw == INVALID_SOCKET) return WSAGetLastError();
    err = px_exclusive(raw);
    if (!err) err = px_status(bind(raw, (SOCKADDR *)&addr, len));
    if (!err) err = px_port(raw, bound);
    if (!err && !CreateIoCompletionPort((HANDLE)raw, d->port, 0, 0)) err = (int)GetLastError();
    channel *s = &d->sockets[i];
    if (err) {
        *bound = 0;
        d->cleanup = px_close(raw);
        if (d->cleanup) {
            s->raw = raw;
            d->closing = 1;
        }
        return err;
    }
    s->raw = raw;
    *token = s->id = (int64_t)((uint64_t)px_ticket() * SOCKETS + i);
    return 0;
}

int32_t px_io_retire(int64_t id, int64_t socket) {
    driver *d = active(id);
    if (!d) return STATE;
    channel *s = lookup(d, socket);
    if (!s) return CLOSED;
    int err = px_close(s->raw);
    if (!err) {
        s->raw = INVALID_SOCKET;
        s->id = 0;
    }
    return err;
}

// Leave the free list or the previous receive lease intact until Windows
// accepts the request. Even an immediate success owes one port packet.
static int submit(driver *d, channel *s, request *r, int kind, int64_t *token) {
    memset(&r->ov, 0, sizeof r->ov);
    int rc;
    if (kind == RX) {
        r->buf.len = d->capacity;
        r->addrlen = sizeof r->address;
        r->flags = 0;
        rc = WSARecvFrom(s->raw, &r->buf, 1, NULL, &r->flags, (SOCKADDR *)&r->address,
                         &r->addrlen, &r->ov, NULL);
    } else {
        rc = WSASendTo(s->raw, &r->buf, 1, NULL, 0, (SOCKADDR *)&r->address,
                       r->addrlen, &r->ov, NULL);
    }
    if (rc == SOCKET_ERROR) {
        int err = WSAGetLastError();
        if (err != WSA_IO_PENDING) return err;
    }
    if (r->state != READY) d->first = r->next;
    r->state = kind;
    r->socket = s->id;
    *token = r->id = (int64_t)((uint64_t)px_ticket() * REQUESTS + (r - d->slots));
    ++d->pending;
    return 0;
}

int32_t px_io_receive(int64_t id, int64_t socket, int64_t *token) {
    *token = 0;
    driver *d = active(id);
    if (!d) return STATE;
    channel *s = lookup(d, socket);
    if (!s) return CLOSED;
    if (d->first == REQUESTS) return FULL;
    return submit(d, s, &d->slots[d->first], RX, token);
}

int32_t px_io_send(int64_t id, int64_t socket, bytes ip, int32_t family, int32_t port,
                   uint32_t scope, bytes src, int64_t *token) {
    *token = 0;
    driver *d = active(id);
    if (!d) return STATE;
    channel *s = lookup(d, socket);
    if (!s) return CLOSED;
    if (src.len < 0) return INVALID_INPUT;
    if (src.len > d->capacity || src.len > (family == 4 ? 65507 : 65527)) return WSAEMSGSIZE;
    if (d->first == REQUESTS) return FULL;
    request *r = &d->slots[d->first];
    SOCKADDR_INET dst;
    int err = px_pack_peer(ip, family, port, scope, &dst, &r->addrlen);
    if (err) return err;
    memcpy(&r->address, &dst, r->addrlen);
    r->buf.len = (ULONG)src.len;
    if (src.len) memcpy(r->buf.buf, src.data, (size_t)src.len);
    return submit(d, s, r, TX, token);
}

int32_t px_io_reply(int64_t id, int64_t received, int64_t *token) {
    *token = 0;
    driver *d = active(id);
    if (!d) return STATE;
    request *r = ready(d, received);
    if (!r) return CLOSED;
    channel *s = lookup(d, r->socket);
    return s ? submit(d, s, r, TX, token) : CLOSED;
}

int32_t px_io_take(int64_t id, int64_t received, bytes dst, int32_t discard) {
    driver *d = active(id);
    if (!d) return STATE;
    request *r = ready(d, received);
    if (!r) return CLOSED;
    if (!discard) {
        if (dst.len < r->buf.len) return FULL;
        if (r->buf.len) memcpy(dst.data, r->buf.buf, r->buf.len);
    }
    recycle(d, r);
    return 0;
}

static void complete(driver *d, const OVERLAPPED_ENTRY *entry, completion *out) {
    request *r = CONTAINING_RECORD(entry->lpOverlapped, request, ov);
    memset(out, 0, sizeof *out);
    out->request = r->id;
    out->socket = r->socket;
    out->kind = r->state;
    DWORD count = entry->dwNumberOfBytesTransferred;
    channel *s = lookup(d, r->socket);
    if (!s) {
        // Retirement revokes even a result already waiting in the queue.
        out->status = CLOSED;
    } else if (r->ov.Internal != 0) {
        // The batch itself can succeed with individual failed requests.
        DWORD flags;
        if (!WSAGetOverlappedResult(s->raw, &r->ov, &count, FALSE, &flags))
            out->status = WSAGetLastError();
    }
    if (!out->status && count > r->buf.len) out->status = WSAEFAULT;
    if (!out->status && r->state == RX) {
        int32_t family = 0, port = 0;
        uint32_t scope = 0;
        bytes ip = {out->peer.ip, 16};
        int expected = r->address.ss_family == AF_INET ? sizeof(SOCKADDR_IN) : sizeof(SOCKADDR_IN6);
        out->status = r->addrlen != expected ? WSAEFAULT :
            px_unpack_peer(&r->address, ip, &family, &port, &scope);
        if (!out->status) {
            out->peer.family = family;
            out->peer.port = port;
            out->peer.scope = scope;
            out->count = (int32_t)count;
            r->buf.len = count;
            r->state = READY;
            return;
        }
    } else if (!out->status) {
        out->count = (int32_t)count;
        if (count != r->buf.len) out->status = SHORT_SEND;
    }
    recycle(d, r);
}

int32_t px_io_poll(int64_t id, completions dst, int32_t ms, int32_t *count) {
    *count = 0;
    driver *d = active(id);
    if (!d) return STATE;
    if (ms < 0 || dst.len < 1) return INVALID_INPUT;
    OVERLAPPED_ENTRY entries[BATCH];
    ULONG n;
    ULONG limit = dst.len > BATCH ? BATCH : (ULONG)dst.len;
    if (!GetQueuedCompletionStatusEx(d->port, entries, limit, &n, (DWORD)ms, FALSE)) {
        DWORD err = GetLastError();
        return err == WAIT_TIMEOUT ? DEADLINE : (int)err;
    }
    for (ULONG i = 0; i < n; ++i) complete(d, &entries[i], &dst.data[i]);
    d->pending -= (int)n;
    *count = (int32_t)n;
    return 0;
}

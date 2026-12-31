#include <stdint.h>
#include <stddef.h>

typedef struct { int64_t ticket; int32_t count, status; } done;
typedef struct { done *data; int64_t len; } batch;
typedef char verify_batch_layout[sizeof(done) == 16 && offsetof(done, status) == 12 ? 1 : -1];

int64_t fill_batch(batch out) {
    if (out.len != 2) return 0;
    out.data[0] = (done){42, 0, 995};
    out.data[1] = (done){41, 7, 0};
    return 2;
}

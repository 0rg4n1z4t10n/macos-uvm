/* What the files of a folder take on the disk. A file with several names counts once, and so do blocks that copies share on APFS. In doubt the count is too high, never too low. */
#ifndef LAB_COUNT_H
#define LAB_COUNT_H
#include <stdint.h>
#include <stdlib.h>

typedef struct { uint64_t clone, file; long long all, own; } count_file; /* CLONE: the same for copies of one file, 0 if it has none that is known */

static inline int count_by_clone(const void *a, const void *b) {
    const count_file *x = a, *y = b;
    return x->clone != y->clone ? (x->clone > y->clone) - (x->clone < y->clone) : (x->file > y->file) - (x->file < y->file);
}

/* Of the files with one clone id: what is each one's own, and what they share. A shared block belongs to two of them at least, so together they share at most half the sum, or, as long as none was
 * changed, just one file. */
static inline long long count_together(count_file *f, size_t n) {
    long long sum = 0;
    qsort(f, n, sizeof *f, count_by_clone);
    for (size_t i = 0, end; i < n; i = end) {
        long long own = 0, shared = 0, most = 0, full = 0;
        size_t files = 0;
        int changed = 0;
        for (end = i; end < n && f[end].clone == f[i].clone; end++) {
            if (end > i && f[end].file == f[end - 1].file) continue;
            long long s = f[end].all > f[end].own && f[end].own >= 0 ? f[end].all - f[end].own : 0;
            files++, own += f[end].all - s, shared += s, full += f[end].all;
            if (s > most) most = s;
            if (f[end].all != f[i].all || s != f[end].all) changed = 1;
        }
        sum += !f[i].clone ? full : own + (!changed || files < 2 || most > shared / 2 ? most : shared / 2);
    }
    return sum;
}
#endif

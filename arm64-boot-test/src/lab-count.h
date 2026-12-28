/* What the files of a folder take on the disk: blocks that several files share on APFS count once, and so does a file with several names. In doubt the count is too high, never too low. */
#ifndef LAB_COUNT_H
#define LAB_COUNT_H
#include <stdint.h>
#include <stdlib.h>

typedef struct { uint64_t at, size; } count_piece; /* of a file, by its place on the disk */

static inline int count_by_place(const void *a, const void *b) {
    const count_piece *x = a, *y = b;
    return (x->at > y->at) - (x->at < y->at);
}

/* The places on the disk that the pieces cover together. */
static inline long long count_once(count_piece *p, size_t n) {
    uint64_t sum = 0, end = 0;
    qsort(p, n, sizeof *p, count_by_place);
    for (size_t i = 0; i < n; i++) {
        uint64_t to = p[i].at + p[i].size, from = p[i].at > end ? p[i].at : end;
        if (to > from) sum += to - from, end = to;
    }
    return (long long)sum;
}

/* The places that the last N pieces cover and the first BEYOND of them don't: what copies of somebody else's files take because they were changed. */
static inline long long count_beyond(count_piece *p, size_t beyond, size_t n) {
    long long theirs = count_once(p, beyond);
    return count_once(p, n) - theirs;
}
#endif

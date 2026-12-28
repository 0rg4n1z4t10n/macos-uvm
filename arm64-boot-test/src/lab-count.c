#include "lab-count.h"
#include "lab-count-mac.h"
#include <fts.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef ATTR_CMNEXT_CLONE_REFCNT
#define ATTR_CMNEXT_CLONE_REFCNT 0x1000
#endif
#define WORTH (4 << 20) /* smaller files count in full */

int count_ask(const char *path, uint64_t *clone, long long *own, uint32_t *copies) {
    struct attrlist want = {.bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_RETURNED_ATTRS, .forkattr = ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_CLONE_REFCNT};
    struct __attribute__((packed)) { uint32_t length; attribute_set_t got; off_t own; uint64_t clone; uint32_t copies; } a = {0};
    if (getattrlist(path, &want, &a, sizeof a, FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW) || (a.got.forkattr & want.forkattr) != want.forkattr) return -1;
    *clone = a.clone, *own = a.own, *copies = a.copies;
    return 0;
}

long long count_folder(const char *folder) {
    char *const at[] = {(char *)(uintptr_t)folder, NULL};
    count_file *f = NULL;
    size_t n = 0, room = 0;
    long long small = 0;
    FTS *t = fts_open(at, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    for (FTSENT *e; t && (e = fts_read(t));) {
        if (e->fts_info != FTS_F && e->fts_info != FTS_D) continue;
        const struct stat *s = e->fts_statp;
        long long all = (long long)s->st_blocks * 512;
        if (e->fts_info == FTS_D || all < WORTH) {
            small += all;
            continue;
        }
        if (n == room) {
            count_file *more = realloc(f, (room = room ? room * 2 : 256) * sizeof *f);
            if (!more) {
                small += all, room = n;
                continue;
            }
            f = more;
        }
        uint32_t copies = 0;
        f[n] = (count_file){.file = s->st_ino, .all = all, .own = all};
        if (count_ask(e->fts_accpath, &f[n].clone, &f[n].own, &copies)) f[n].clone = 0, f[n].own = all;
        n++;
    }
    if (t) fts_close(t);
    small += count_together(f, n);
    free(f);
    return small;
}

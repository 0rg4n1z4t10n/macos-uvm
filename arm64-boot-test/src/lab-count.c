#include "lab-count.h"
#include "lab-count-mac.h"
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <unistd.h>

#define WORTH (4 << 20) /* smaller files count in full */
#define MOST_PIECES 400000

typedef struct {
    uint64_t file;
    long long all, mapped;
    struct timespec changed;
    count_piece *piece;
    size_t n, room;
    int seen;
} known_file;

static known_file *known;
static size_t knowns;

/* Whether FILE shares blocks with another. If macOS doesn't say, it may. */
static int shares(const char *path, long long all) {
    struct attrlist want = {.bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_RETURNED_ATTRS, .forkattr = ATTR_CMNEXT_PRIVATESIZE};
    struct __attribute__((packed)) { uint32_t length; attribute_set_t got; off_t own; } a = {0};
    return getattrlist(path, &want, &a, sizeof a, FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW) || !(a.got.forkattr & ATTR_CMNEXT_PRIVATESIZE) || a.own < all;
}

static int add(known_file *k, uint64_t at, uint64_t size) {
    if (k->n && k->piece[k->n - 1].at + k->piece[k->n - 1].size == at) return k->piece[k->n - 1].size += size, k->mapped += (long long)size, 1;
    if (k->n == MOST_PIECES) return 0;
    if (k->n == k->room) {
        count_piece *more = realloc(k->piece, (k->room ? k->room * 2 : 64) * sizeof *more);
        if (!more) return 0;
        k->piece = more, k->room = k->room ? k->room * 2 : 64;
    }
    k->piece[k->n++] = (count_piece){at, size}, k->mapped += (long long)size;
    return 1;
}

/* Where a file's blocks lie. What macOS doesn't tell stays out of MAPPED and counts in full. */
static void map(known_file *k, const char *path) {
    k->n = 0, k->mapped = 0;
    int f = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (f < 0) return;
    for (off_t from = 0, end; (from = lseek(f, from, SEEK_DATA)) >= 0; from = end) {
        if ((end = lseek(f, from, SEEK_HOLE)) <= from) break;
        for (off_t at = from; at < end;) {
            struct log2phys p = {.l2p_contigbytes = end - at, .l2p_devoffset = at};
            if (fcntl(f, F_LOG2PHYS_EXT, &p) || p.l2p_contigbytes <= 0 || p.l2p_devoffset < 0) goto out;
            off_t size = p.l2p_contigbytes < end - at ? p.l2p_contigbytes : end - at;
            if (!add(k, (uint64_t)p.l2p_devoffset, ((uint64_t)size + 4095) / 4096 * 4096)) goto out;
            at += size;
        }
    }
out:
    close(f);
}

static known_file *look_up(uint64_t file) {
    for (size_t i = 0; i < knowns; i++) if (known[i].file == file) return &known[i];
    known_file *more = realloc(known, (knowns + 1) * sizeof *known);
    if (!more) return NULL;
    known = more, known[knowns] = (known_file){.file = file, .all = -1};
    return &known[knowns++];
}

long long count_folder(const char *folder) {
    char *const at[] = {(char *)(uintptr_t)folder, NULL};
    long long sum = 0;
    size_t n = 0;
    for (size_t i = 0; i < knowns; i++) known[i].seen = 0;
    FTS *t = fts_open(at, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    for (FTSENT *e; t && (e = fts_read(t));) {
        if (e->fts_info != FTS_F && e->fts_info != FTS_D) continue;
        const struct stat *s = e->fts_statp;
        long long all = (long long)s->st_blocks * 512;
        known_file *k = e->fts_info == FTS_D || all < WORTH ? NULL : look_up(s->st_ino);
        if (k && k->seen) continue;
        if (!k) {
            sum += all;
            continue;
        }
        k->seen = 1;
        if (!shares(e->fts_accpath, all)) k->n = 0, k->mapped = 0, k->all = -1;
        else if (k->all != all || memcmp(&k->changed, &s->st_mtimespec, sizeof k->changed)) map(k, e->fts_accpath), k->all = all, k->changed = s->st_mtimespec;
        if (all > k->mapped) sum += all - k->mapped;
        n += k->n;
    }
    if (t) fts_close(t);
    count_piece *p = malloc((n + 1) * sizeof *p);
    size_t m = 0, left = 0;
    for (size_t i = 0; i < knowns; i++) {
        if (!known[i].seen) {
            free(known[i].piece);
            continue;
        }
        if (p) memcpy(p + m, known[i].piece, known[i].n * sizeof *p), m += known[i].n;
        else sum += known[i].mapped;
        known[left++] = known[i];
    }
    knowns = left;
    if (p) sum += count_once(p, m);
    free(p);
    return sum;
}

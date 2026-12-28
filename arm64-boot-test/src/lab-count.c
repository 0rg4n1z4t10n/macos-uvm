#include "lab-count.h"
#include "lab-count-mac.h"
#include <fcntl.h>
#include <fts.h>
#include <string.h>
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

/* What a folder's small files take. Its large ones are SEEN then, and N grows by the number of their pieces. LEFT_OUT is a folder in it that doesn't count. */
static long long look_at(const char *folder, const struct stat *left_out, int seen, size_t *n) {
    char *const at[] = {(char *)(uintptr_t)folder, NULL};
    long long sum = 0;
    FTS *t = fts_open(at, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    for (FTSENT *e; t && (e = fts_read(t));) {
        if (e->fts_info != FTS_F && e->fts_info != FTS_D) continue;
        const struct stat *s = e->fts_statp;
        if (left_out && e->fts_info == FTS_D && s->st_ino == left_out->st_ino && s->st_dev == left_out->st_dev) {
            fts_set(t, e, FTS_SKIP);
            continue;
        }
        long long all = (long long)s->st_blocks * 512;
        known_file *k = e->fts_info == FTS_D || all < WORTH ? NULL : look_up(s->st_ino);
        if (k && k->seen) continue;
        if (!k) {
            sum += all;
            continue;
        }
        k->seen = seen;
        if (k->all != all || memcmp(&k->changed, &s->st_mtimespec, sizeof k->changed)) map(k, e->fts_accpath), k->all = all, k->changed = s->st_mtimespec;
        if (all > k->mapped) sum += all - k->mapped;
        *n += k->n;
    }
    if (t) fts_close(t);
    return sum;
}

long long count_folder_in(const char *folder, const char *ours) {
    struct stat own;
    size_t others = 0, n = 0, m = 0, left = 0;
    for (size_t i = 0; i < knowns; i++) known[i].seen = 0;
    if (ours && !stat(folder, &own)) look_at(ours, &own, 1, &others);
    long long sum = look_at(folder, NULL, 2, &n);
    count_piece *p = malloc((others + n + 1) * sizeof *p);
    for (int whose = 1; whose <= 2; whose++) {
        if (whose == 2) others = m;
        for (size_t i = 0; i < knowns; i++) {
            if (known[i].seen != whose) continue;
            if (p && known[i].n) memcpy(p + m, known[i].piece, known[i].n * sizeof *p), m += known[i].n;
            if (!p && whose == 2) sum += known[i].mapped;
        }
    }
    for (size_t i = 0; i < knowns; i++) {
        if (known[i].seen) known[left++] = known[i];
        else free(known[i].piece);
    }
    knowns = left;
    if (p) sum += count_beyond(p, others, m);
    free(p);
    return sum;
}

long long count_folder(const char *folder) { return count_folder_in(folder, NULL); }

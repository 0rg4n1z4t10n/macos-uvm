#include "pieces.h"
#include "aes.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif

size_t (*piece_lzfse)(uint8_t *, size_t, const uint8_t *, size_t);
size_t (*piece_zlib)(uint8_t *, size_t, const uint8_t *, size_t);

static uint64_t le(const uint8_t *p, int n) {
    uint64_t v = 0;
    for (int i = n; i--;) v = v << 8 | p[i];
    return v;
}

/* ---- the archive ---- */

static void hmac(const uint8_t key[32], const uint8_t *text, size_t n, uint8_t out[32]) {
    uint8_t in[64 + 256] = {0}, last[64 + 32] = {0};
    for (int i = 0; i < 64; i++) in[i] = (i < 32 ? key[i] : 0) ^ 0x36, last[i] = (i < 32 ? key[i] : 0) ^ 0x5c;
    memcpy(in + 64, text, n);
    sha256(in, 64 + n, last + 64);
    sha256(last, sizeof last, out);
}

static void derive(const uint8_t key[32], const uint8_t salt[32], const char *label, const uint8_t *more, size_t n_more, uint8_t *out, size_t size) {
    static const uint8_t none[32];
    uint8_t first[32], text[128], last[32];
    size_t n = 0, name = strlen(label);
    hmac(salt ? salt : none, key, 32, first);
    for (uint8_t round = 1; n < size; round++) {
        size_t used = round > 1 ? 32 : 0;
        memcpy(text, last, used);
        memcpy(text + used, label, name), used += name;
        memcpy(text + used, more, n_more), used += n_more;
        text[used++] = round;
        hmac(first, text, used, last);
        size_t some = size - n < 32 ? size - n : 32;
        memcpy(out + n, last, some), n += some;
    }
}

/* AES-256 in counter mode. KEYS: 32 bytes for the checks, 32 for the key, 16 for the counter's start. */
static bool uncover(const uint8_t keys[80], uint8_t *data, size_t n) {
    enum { BLOCKS = 4096 };
    uint8_t *in = malloc(2 * BLOCKS * 16), *out = in + BLOCKS * 16, counter[16];
    if (!in) return false;
    memcpy(counter, keys + 64, 16);
    bool ok = true;
    for (size_t at = 0; at < n && ok; at += BLOCKS * 16) {
        size_t some = n - at < BLOCKS * 16 ? n - at : BLOCKS * 16, blocks = (some + 15) / 16;
        for (size_t b = 0; b < blocks; b++) {
            memcpy(in + b * 16, counter, 16);
            for (int i = 16; i-- && !++counter[i];) {}
        }
        ok = aes_crypt(true, keys + 32, 32, NULL, in, out, (uint32_t)blocks * 16);
        for (size_t i = 0; i < some; i++) data[at + i] ^= out[i];
    }
    free(in);
    return ok;
}

enum { KEPT = 96, SUM = 32, ENTRY = 8 + SUM };
typedef struct { uint64_t start, *at; uint32_t *full, *packed; uint8_t *sums, key[32]; } cluster;
struct sealed {
    piece_reader read;
    void *ctx;
    uint8_t main[32], way;
    uint64_t size, first;
    uint32_t segment, count, clusters, known;
    cluster *cluster;
    struct { uint64_t n, used; uint8_t *data; } kept[KEPT];
    uint64_t turn;
};

size_t sealed_head(const uint8_t start[12]) {
    size_t n = le(start + 8, 4);
    return memcmp(start, "AEA1", 4) || n > 1 << 20 ? 0 : 12 + n;
}

void sealed_close(sealed *s) {
    if (!s) return;
    for (uint32_t i = 0; i < s->known; i++) free(s->cluster[i].at), free(s->cluster[i].full), free(s->cluster[i].packed), free(s->cluster[i].sums);
    for (int i = 0; i < KEPT; i++) free(s->kept[i].data);
    free(s->cluster);
    free(s);
}

sealed *sealed_open(piece_reader read, void *ctx, const uint8_t key[32]) {
    uint8_t start[12], head[144], keys[80];
    size_t n = read(ctx, 0, start, 12) ? sealed_head(start) : 0;
    /* The profile without a signature, which is the one that restore images use. */
    if (!n || le(start + 4, 3) != 1 || !read(ctx, n, head, sizeof head)) return NULL;
    sealed *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->read = read, s->ctx = ctx, s->first = n + sizeof head;
    derive(key, head, "AEA_AMK", start + 4, 4, s->main, 32);
    derive(s->main, NULL, "AEA_RHEK", start, 0, keys, 80);
    uint8_t *root = head + 64;
    bool ok = uncover(keys, root, 48);
    for (int i = 26; i < 48; i++) ok = ok && !root[i];
    s->size = le(root, 8), s->segment = (uint32_t)le(root + 16, 4), s->count = (uint32_t)le(root + 20, 4), s->way = root[24];
    ok = ok && s->segment >= 4096 && s->segment <= 16 << 20 && s->count && s->count <= 4096 && root[25] == 2 && (s->way == 'e' || s->way == '-') && s->size < 1ull << 40;
    if (ok) s->clusters = (uint32_t)((s->size + (uint64_t)s->segment * s->count - 1) / ((uint64_t)s->segment * s->count));
    if (ok) s->cluster = calloc(s->clusters + 1, sizeof *s->cluster);
    if (!ok || !s->cluster) return sealed_close(s), NULL;
    s->cluster[0].start = s->first;
    return s;
}

/* A cluster begins with the sizes of its segments. Where the next one begins follows from them. */
static cluster *cluster_of(sealed *s, uint32_t n) {
    if (n >= s->clusters) return NULL;
    while (s->known <= n) {
        uint32_t id = s->known;
        cluster *c = &s->cluster[id];
        uint8_t number[4] = {(uint8_t)id, (uint8_t)(id >> 8), (uint8_t)(id >> 16), (uint8_t)(id >> 24)}, keys[80], *table = malloc((size_t)s->count * ENTRY);
        c->at = calloc(s->count, 8), c->full = calloc(s->count, 4), c->packed = calloc(s->count, 4), c->sums = malloc((size_t)s->count * SUM);
        derive(s->main, NULL, "AEA_CK", number, 4, c->key, 32);
        derive(c->key, NULL, "AEA_CHEK", number, 0, keys, 80);
        bool ok = table && c->at && c->full && c->packed && c->sums && s->read(s->ctx, c->start, table, (size_t)s->count * ENTRY) && uncover(keys, table, (size_t)s->count * ENTRY);
        uint64_t at = c->start + (uint64_t)s->count * ENTRY + 32 + 32ull * s->count, whole = 0, cover = (uint64_t)s->segment * s->count;
        for (uint32_t i = 0; ok && i < s->count; i++) {
            const uint8_t *e = table + i * ENTRY;
            c->at[i] = at, c->full[i] = (uint32_t)le(e, 4), c->packed[i] = (uint32_t)le(e + 4, 4);
            memcpy(c->sums + i * SUM, e + 8, SUM);
            at += c->packed[i], whole += c->full[i];
            ok = c->full[i] <= s->segment && c->packed[i] <= s->segment;
        }
        free(table);
        if (!ok || whole != (s->size - id * cover < cover ? s->size - id * cover : cover)) {
            free(c->at), free(c->full), free(c->packed), free(c->sums);
            c->at = NULL, c->full = c->packed = NULL, c->sums = NULL;
            return NULL;
        }
        s->cluster[++s->known].start = at;
    }
    return &s->cluster[n];
}

static const uint8_t *kept(sealed *s, uint64_t n) {
    for (int i = 0; i < KEPT; i++) if (s->kept[i].data && s->kept[i].n == n) return s->kept[i].used = ++s->turn, s->kept[i].data;
    return NULL;
}

/* Fetches segment N and those after it up to LAST that lie in the same cluster, with one read. */
static bool fetch(sealed *s, uint64_t n, uint64_t last) {
    cluster *c = cluster_of(s, (uint32_t)(n / s->count));
    if (!c) return false;
    uint32_t from = (uint32_t)(n % s->count), to = from;
    while (to + 1 < s->count && n + (to - from) < last && to - from < 31 && !kept(s, n + (to - from) + 1)) to++;
    size_t size = (size_t)(c->at[to] + c->packed[to] - c->at[from]);
    uint8_t *raw = malloc(size + 1);
    bool ok = raw && s->read(s->ctx, c->at[from], raw, size);
    for (uint32_t i = from; ok && i <= to; i++) {
        uint8_t number[4] = {(uint8_t)i, (uint8_t)(i >> 8), (uint8_t)(i >> 16), 0}, keys[80], sum[32], *packed = raw + (c->at[i] - c->at[from]), *full = calloc(1, s->segment);
        derive(c->key, NULL, "AEA_SK", number, 4, keys, 80);
        ok = full && uncover(keys, packed, c->packed[i]);
        if (ok && c->packed[i] == c->full[i]) memcpy(full, packed, c->full[i]);
        else if (ok) ok = piece_lzfse(full, c->full[i], packed, c->packed[i]) == c->full[i];
        if (ok) sha256(full, c->full[i], sum), ok = !memcmp(sum, c->sums + i * SUM, SUM);
        if (!ok) { free(full); break; }
        int oldest = 0;
        for (int k = 1; k < KEPT; k++) if (s->kept[k].used < s->kept[oldest].used) oldest = k;
        free(s->kept[oldest].data);
        s->kept[oldest].data = full, s->kept[oldest].n = n + (i - from), s->kept[oldest].used = ++s->turn;
    }
    free(raw);
    return ok;
}

bool sealed_read(void *ctx, uint64_t at, void *to, size_t n) {
    sealed *s = ctx;
    if (at > s->size || n > s->size - at) return false;
    for (uint8_t *out = to; n;) {
        uint64_t id = at / s->segment, last = (at + n - 1) / s->segment;
        const uint8_t *data = kept(s, id);
        if (!data && (!fetch(s, id, last) || !(data = kept(s, id)))) return false;
        size_t in = (size_t)(at % s->segment), some = s->segment - in < n ? s->segment - in : n;
        memcpy(out, data + in, some);
        out += some, at += some, n -= some;
    }
    return true;
}

/* ---- the volume, after Apple's File System Reference ---- */

enum { BLOCK = 4096, NODES = 1024, INODE = 3, XATTR = 4, EXTENT = 8, NAME = 9, DEEPEST = 24 };
struct volume {
    piece_reader read;
    void *ctx;
    uint64_t root, map, extents;
    bool root_direct, extents_direct;
    struct { uint64_t block, used; uint8_t *data; } node[NODES];
    uint64_t turn;
    long files;
};

static bool block(volume *v, uint64_t n, uint8_t *to) { return n < 1ull << 40 && v->read(v->ctx, n * BLOCK, to, BLOCK); }

/* A block of a tree. It stays valid until NODES others were asked for. */
static const uint8_t *node(volume *v, uint64_t n) {
    int oldest = 0;
    for (int i = 0; i < NODES; i++) {
        if (v->node[i].data && v->node[i].block == n) return v->node[i].used = ++v->turn, v->node[i].data;
        if (v->node[i].used < v->node[oldest].used) oldest = i;
    }
    if (!v->node[oldest].data && !(v->node[oldest].data = malloc(BLOCK))) return NULL;
    v->node[oldest].used = 0, v->node[oldest].block = UINT64_MAX;
    if (!block(v, n, v->node[oldest].data)) return NULL;
    v->node[oldest].block = n, v->node[oldest].used = ++v->turn;
    return v->node[oldest].data;
}

typedef struct { const uint8_t *key, *value; unsigned n_key, n_value; } entry;

static bool entry_of(const uint8_t *b, unsigned i, entry *e) {
    unsigned flags = (unsigned)le(b + 32, 2), toc = 56 + (unsigned)le(b + 40, 2), keys = toc + (unsigned)le(b + 42, 2), end = BLOCK - (flags & 1 ? 40 : 0);
    unsigned each = flags & 4 ? 4 : 8, at = toc + i * each;
    if (at + each > BLOCK) return false;
    unsigned k = keys + (unsigned)le(b + at, 2), back = (unsigned)le(b + at + (flags & 4 ? 2 : 4), 2);
    e->n_key = flags & 4 ? 16 : (unsigned)le(b + at + 2, 2);
    e->n_value = back == 0xffff ? 0 : flags & 4 ? (back < 16 ? back : 16) : (unsigned)le(b + at + 6, 2);
    if (e->n_key < 8 || k + e->n_key > BLOCK || (back != 0xffff && (back > end || end - back + e->n_value > BLOCK))) return false;
    e->key = b + k, e->value = back == 0xffff ? b : b + end - back;
    return true;
}

/* Tells of every entry whose key starts with WANT, in order, until TELL says true. Returns 1 then, 0 at the end, -1 for a bad tree. */
typedef bool (*teller)(void *to, const entry *e);
static uint64_t place_of(volume *v, uint64_t id);

/* Keys are in the order of their first number, for a volume's own tree first the object, in the lower 60 bits, and then the kind. */
static int order_of(uint64_t a, uint64_t b, bool kinds) {
    uint64_t x = kinds ? a << 4 >> 4 : a, y = kinds ? b << 4 >> 4 : b;
    if (x != y) return x < y ? -1 : 1;
    return a == b ? 0 : a < b ? -1 : 1;
}

static int scan(volume *v, uint64_t at, bool direct, bool kinds, uint64_t want, teller tell, void *to, int deep) {
    uint8_t *b = malloc(BLOCK);
    const uint8_t *found = b && deep < DEEPEST ? node(v, at) : NULL;
    int result = found ? 0 : -1;
    if (found) memcpy(b, found, BLOCK);
    unsigned level = found ? (unsigned)le(b + 34, 2) : 0, count = found ? (unsigned)le(b + 36, 4) : 0;
    for (unsigned i = 0; !result && i < count; i++) {
        entry e, next;
        if (!entry_of(b, i, &e)) { result = -1; break; }
        int way = order_of(le(e.key, 8), want, kinds);
        if (way > 0) break;
        if (!level) {
            if (!way && tell(to, &e)) result = 1;
            continue;
        }
        if (i + 1 < count && (!entry_of(b, i + 1, &next) || order_of(le(next.key, 8), want, kinds) < 0)) continue;
        if (e.n_value < 8) { result = -1; break; }
        uint64_t child = le(e.value, 8);
        if (!direct) child = place_of(v, child);
        result = child ? scan(v, child, direct, kinds, want, tell, to, deep + 1) : -1;
    }
    free(b);
    return result;
}

static bool take_place(void *to, const entry *e) {
    if (e->n_value >= 16) *(uint64_t *)to = le(e->value + 8, 8);
    return false;
}
/* Where an object is now. The map has older places too, and the newest comes last. */
static uint64_t place_of(volume *v, uint64_t id) {
    uint64_t at = 0;
    return scan(v, v->map, true, false, id, take_place, &at, 0) < 0 ? 0 : at;
}

static uint64_t map_tree(volume *v, uint64_t at) {
    uint8_t b[BLOCK];
    return at && block(v, at, b) ? le(b + 48, 8) : 0;
}

volume *volume_open(piece_reader read, void *ctx) {
    volume *v = calloc(1, sizeof *v);
    uint8_t first[BLOCK], b[BLOCK];
    if (!v) return NULL;
    v->read = read, v->ctx = ctx;
    if (!block(v, 0, first) || memcmp(first + 32, "NXSB", 4) || le(first + 36, 4) != BLOCK) return volume_close(v), NULL;
    uint64_t base = le(first + 112, 8), blocks = le(first + 104, 4) & 0x7fffffff;
    for (uint64_t i = 0; i < blocks && i < 1024; i++)
        if (block(v, base + i, b) && !memcmp(b + 32, "NXSB", 4) && le(b + 16, 8) > le(first + 16, 8)) memcpy(first, b, BLOCK);
    v->map = map_tree(v, le(first + 160, 8));
    uint64_t at = v->map ? place_of(v, le(first + 184, 8)) : 0;
    if (!at || !block(v, at, b) || memcmp(b + 32, "APSB", 4)) return volume_close(v), NULL;
    v->map = map_tree(v, le(b + 128, 8));
    v->root_direct = le(b + 116, 4) >> 30 & 1, v->extents_direct = le(b + 1040, 4) >> 30 & 1;
    v->root = le(b + 136, 8), v->extents = le(b + 1032, 8);
    if (!v->root_direct) v->root = place_of(v, v->root);
    /* macOS 11 has this tree at a fixed place without saying so. */
    uint64_t moved = v->extents && !v->extents_direct ? place_of(v, v->extents) : 0;
    if (moved) v->extents = moved; else v->extents_direct = true;
    if (!v->root) return volume_close(v), NULL;
    for (int i = 0; i < NODES; i++) free(v->node[i].data), v->node[i].data = NULL, v->node[i].used = 0;
    return v;
}

void volume_close(volume *v) {
    for (int i = 0; v && i < NODES; i++) free(v->node[i].data);
    free(v);
}

static int records(volume *v, uint64_t id, uint64_t kind, teller tell, void *to) { return scan(v, v->root, v->root_direct, true, id | kind << 60, tell, to, 0); }

typedef struct { uint64_t stream, size; uint32_t flags; unsigned mode; bool there; } inode;
static bool take_inode(void *to, const entry *e) {
    inode *n = to;
    const uint8_t *p = e->value;
    if (e->n_value < 92) return true;
    n->there = true, n->stream = le(p + 8, 8), n->flags = (uint32_t)le(p + 68, 4), n->mode = (unsigned)le(p + 80, 2);
    unsigned count = e->n_value >= 96 ? (unsigned)le(p + 92, 2) : 0, at = 96 + 4 * count;
    for (unsigned i = 0; i < count && at <= e->n_value; i++) {
        unsigned size = (unsigned)le(p + 96 + 4 * i + 2, 2);
        if (p[96 + 4 * i] == 8 && at + 8 <= e->n_value) n->size = le(p + at, 8);
        at += (size + 7) & ~7u;
    }
    return true;
}

typedef struct { volume *v; uint8_t *data; uint64_t size; bool bad; } filling;
static bool take_extent(void *to, const entry *e) {
    filling *f = to;
    if (e->n_key < 16 || e->n_value < 16) return f->bad = true;
    uint64_t at = le(e->key + 8, 8), n = le(e->value, 8) << 8 >> 8, from = le(e->value + 8, 8);
    if (at >= f->size || !from) return false;
    if (n > f->size - at) n = f->size - at;
    return f->bad = !f->v->read(f->v->ctx, from * BLOCK, f->data + at, (size_t)n);
}

static uint8_t *stream(volume *v, uint64_t id, uint64_t size) {
    filling f = {v, size < 4ull << 30 ? calloc(1, (size_t)size + 1) : NULL, size, false};
    if (!f.data) return NULL;
    int bad = v->extents ? scan(v, v->extents, v->extents_direct, false, id, take_extent, &f, 0) : records(v, id, EXTENT, take_extent, &f);
    if (bad >= 0 && !f.bad) return f.data;
    free(f.data);
    return NULL;
}

typedef struct { const char *name; uint8_t *data; uint64_t size, stream; bool there; } attribute;
static bool take_attribute(void *to, const entry *e) {
    attribute *a = to;
    unsigned n = e->n_key > 10 ? (unsigned)le(e->key + 8, 2) : 0;
    if (!n || 10 + n > e->n_key || n != strlen(a->name) + 1 || memcmp(e->key + 10, a->name, n - 1)) return false;
    unsigned flags = (unsigned)le(e->value, 2), size = (unsigned)le(e->value + 2, 2);
    if (e->n_value < 4 + size) return true;
    if (flags & 1) a->stream = le(e->value + 4, 8), a->size = le(e->value + 12, 8), a->there = size >= 16;
    else if ((a->data = malloc(size + 1))) memcpy(a->data, e->value + 4, a->size = size), a->there = true;
    return true;
}
static bool attribute_of(volume *v, uint64_t id, attribute *a) {
    if (records(v, id, XATTR, take_attribute, a) < 0 || !a->there) return false;
    if (!a->data) a->data = stream(v, a->stream, a->size);
    return a->data;
}

size_t lzvn(uint8_t *out, size_t room, const uint8_t *in, size_t size);

/* One piece of 64 KB of a compressed file. */
static bool unfold(unsigned kind, const uint8_t *from, size_t n, uint8_t *to, size_t size) {
    if (n == size + 1 || kind == 9 || kind == 10) return n > size && memcpy(to, from + n - size, size);
    if (kind == 3 || kind == 4) return n > 2 && piece_zlib(to, size, from + 2, n - 2) == size;
    if (kind == 11 || kind == 12) return piece_lzfse(to, size, from, n) == size;
    if (kind != 7 && kind != 8) return false;
    /* macOS 11's files have no mark for the end, and the decoder of LZFSE refuses them. */
    if (lzvn(to, size, from, n) == size) return true;
    /* LZVN, which the decoder of LZFSE takes as a block of its own. That one has to end with the mark for it, without the padding that a file may have after it. */
    while (n > 8 && !from[n - 1] && !from[n - 8]) n--;
    uint8_t *whole = malloc(12 + n + 4);
    if (!whole) return false;
    memcpy(whole, "bvxn", 4);
    for (int i = 0; i < 4; i++) whole[4 + i] = (uint8_t)(size >> 8 * i), whole[8 + i] = (uint8_t)(n >> 8 * i);
    memcpy(whole + 12, from, n);
    memcpy(whole + 12 + n, "bvx$", 4);
    bool ok = piece_lzfse(to, size, whole, 12 + n + 4) == size;
    free(whole);
    return ok;
}

static uint8_t *compressed(volume *v, uint64_t id, uint64_t *size) {
    enum { STEP = 65536 };
    attribute about = {.name = "com.apple.decmpfs"}, fork = {.name = "com.apple.ResourceFork"};
    uint8_t *out = NULL;
    if (!attribute_of(v, id, &about) || about.size < 16) goto out;
    unsigned kind = (unsigned)le(about.data + 4, 4);
    *size = le(about.data + 8, 8);
    if (*size > 3ull << 30 || !(out = malloc((size_t)*size + 1))) goto out;
    bool ok = true;
    if (kind & 1) {
        ok = !*size || unfold(kind, about.data + 16, (size_t)about.size - 16, out, (size_t)*size);
    } else {
        ok = attribute_of(v, id, &fork) && fork.size >= 8;
        /* Zlib's pieces are in a resource, with a table of places and sizes. The others have only a table of places. */
        uint64_t base = !ok || kind != 4 ? 0 : (uint64_t)fork.data[0] << 24 | fork.data[1] << 16 | fork.data[2] << 8 | fork.data[3], pieces = (*size + STEP - 1) / STEP;
        base += kind == 4 ? 4 : 0;
        for (uint64_t i = 0; ok && i < pieces; i++) {
            uint64_t entry = kind == 4 ? base + 4 + 8 * i : 4 * i, at, n;
            if (entry + 8 > fork.size) { ok = false; break; }
            at = le(fork.data + entry, 4), n = le(fork.data + entry + 4, 4);
            if (kind == 4) at += base;
            else n = n > at ? n - at : 0;
            uint64_t want = *size - i * STEP < STEP ? *size - i * STEP : STEP;
            ok = at <= fork.size && n <= fork.size - at && n && unfold(kind, fork.data + at, (size_t)n, out + i * STEP, (size_t)want);
        }
    }
    if (!ok) free(out), out = NULL;
out:
    free(about.data), free(fork.data);
    return out;
}

typedef struct { char (*names)[256]; uint64_t *ids; unsigned count, room; const char *want; uint64_t found; bool bad; } folder;
static bool take_name(void *to, const entry *e) {
    folder *f = to;
    unsigned n = e->n_key > 12 ? (unsigned)le(e->key + 8, 4) & 1023 : 0;
    if (!n || n > 256 || 12 + n > e->n_key || e->n_value < 18 || e->key[11 + n] || memchr(e->key + 12, '/', n)) return f->bad = true;
    const char *name = (const char *)e->key + 12;
    if (f->want) return !strcmp(name, f->want) && (f->found = le(e->value, 8));
    if (!strcmp(name, ".") || !strcmp(name, "..")) return f->bad = true;
    if (f->count == f->room) {
        unsigned room = f->room ? f->room * 2 : 64;
        void *names = realloc(f->names, room * sizeof *f->names), *ids = names ? realloc(f->ids, room * sizeof *f->ids) : NULL;
        if (names) f->names = names;
        if (!ids) return f->bad = true;
        f->ids = ids, f->room = room;
    }
    strcpy(f->names[f->count], name);
    f->ids[f->count++] = le(e->value, 8);
    return false;
}

static bool copy(volume *v, uint64_t id, const char *to, int deep) {
    inode n = {0};
    if (deep > 64 || records(v, id, INODE, take_inode, &n) < 0 || !n.there) return fprintf(stderr, "%s: can't be read\n", to), false;
    unsigned kind = n.mode >> 12;
    bool ok = true;
    if (kind == 4) {
        if (mkdir(to, 0755) && errno != EEXIST) return perror(to), false;
        folder f = {0};
        ok = records(v, id, NAME, take_name, &f) >= 0 && !f.bad;
        for (unsigned i = 0; ok && i < f.count; i++) {
            char path[4096];
            ok = snprintf(path, sizeof path, "%s/%s", to, f.names[i]) < (int)sizeof path && copy(v, f.ids[i], path, deep + 1);
        }
        free(f.names), free(f.ids);
        chmod(to, n.mode & 0755);
    } else if (kind == 10) {
        attribute a = {.name = "com.apple.fs.symlink"};
        ok = attribute_of(v, id, &a) && a.size;
        if (ok) a.data[a.size] = 0, unlink(to), ok = !symlink((char *)a.data, to), v->files++;
        free(a.data);
    } else if (kind == 8) {
        uint8_t *data = n.flags & 0x20 ? compressed(v, id, &n.size) : stream(v, n.stream, n.size);
        unlink(to);
        int fd = data ? open(to, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600) : -1;
        ok = fd >= 0;
        for (uint64_t at = 0; ok && at < n.size;) {
            ssize_t some = write(fd, data + at, n.size - at < 1 << 30 ? (size_t)(n.size - at) : 1 << 30);
            ok = some > 0, at += ok ? (uint64_t)some : 0;
        }
        if (fd >= 0) fchmod(fd, n.mode & 0755), close(fd), v->files++;
        free(data);
    }
    if (!ok) fprintf(stderr, "%s: couldn't be copied\n", to);
    return ok;
}

static uint64_t find(volume *v, const char *path) {
    uint64_t id = 2;
    char part[256];
    for (const char *p = path; *p; p += strcspn(p, "/")) {
        p += strspn(p, "/");
        size_t n = strcspn(p, "/");
        if (!n) break;
        if (n >= sizeof part) return 0;
        memcpy(part, p, n), part[n] = 0;
        folder f = {.want = part};
        if (records(v, id, NAME, take_name, &f) < 0 || !f.found) return fprintf(stderr, "%s isn't in this system\n", path), 0;
        id = f.found;
    }
    return id;
}

long volume_copy(volume *v, const char *path, const char *to) {
    uint64_t id = find(v, path);
    v->files = 0;
    return id && copy(v, id, to, 0) ? v->files : -1;
}

typedef struct { uint64_t at, size, from; } extent;
enum { UNPACKED = 64, STEP = 65536 };
/* A compressed file's pieces of 64 KB lie in its resource fork, which RAW is about then. */
struct volume_file {
    volume *v;
    extent *all;
    size_t count, room;
    uint64_t raw, size, turn;
    unsigned kind;
    uint64_t *place;
    struct { uint64_t n, used; uint8_t *data; } kept[UNPACKED];
};

static bool note_extent(void *to, const entry *e) {
    volume_file *f = to;
    if (e->n_key < 16 || e->n_value < 16) return false;
    if (f->count == f->room) {
        extent *more = realloc(f->all, (f->room = f->room ? f->room * 2 : 64) * sizeof *more);
        if (!more) return f->raw = 0, true;
        f->all = more;
    }
    f->all[f->count++] = (extent){le(e->key + 8, 8), le(e->value, 8) << 8 >> 8, le(e->value + 8, 8)};
    return false;
}

static bool raw_read(volume_file *f, uint64_t at, void *to, size_t n) {
    if (at > f->raw || n > f->raw - at) return false;
    for (uint8_t *out = to; n;) {
        size_t i = 0;
        while (i < f->count && (at < f->all[i].at || at - f->all[i].at >= f->all[i].size)) i++;
        if (i == f->count) return false;
        uint64_t in = at - f->all[i].at, some = f->all[i].size - in < n ? f->all[i].size - in : n;
        if (!f->all[i].from) memset(out, 0, (size_t)some);
        else if (!f->v->read(f->v->ctx, f->all[i].from * BLOCK + in, out, (size_t)some)) return false;
        out += some, at += some, n -= (size_t)some;
    }
    return true;
}

/* Where each piece begins and ends in the resource fork. */
static bool places_of(volume_file *f) {
    uint64_t pieces = (f->size + STEP - 1) / STEP, base = 0;
    size_t each = f->kind == 4 ? 8 : 4, n = (size_t)pieces * each + (f->kind == 4 ? 0 : 4);
    uint8_t head[4], *table = pieces && pieces < 1 << 20 ? malloc(n) : NULL;
    f->place = table ? calloc((size_t)pieces, 16) : NULL;
    bool ok = f->place;
    if (ok && f->kind == 4) ok = raw_read(f, 0, head, 4), base = ((uint64_t)head[0] << 24 | head[1] << 16 | head[2] << 8 | head[3]) + 4;
    ok = ok && raw_read(f, f->kind == 4 ? base + 4 : 0, table, n);
    for (uint64_t i = 0; ok && i < pieces; i++) {
        uint64_t at = le(table + each * i, 4), next = le(table + each * i + 4, 4);
        f->place[2 * i] = base + at, f->place[2 * i + 1] = f->kind == 4 ? next : next - at;
        ok = f->kind == 4 || next > at;
    }
    free(table);
    return ok;
}

void volume_file_close(volume_file *f) {
    for (int i = 0; f && i < UNPACKED; i++) free(f->kept[i].data);
    if (f) free(f->all), free(f->place);
    free(f);
}

volume_file *volume_file_open(volume *v, const char *path) {
    inode n = {0};
    uint64_t id = find(v, path), at;
    volume_file *f = calloc(1, sizeof *f);
    if (!f || !id || records(v, id, INODE, take_inode, &n) < 0 || !n.there || n.mode >> 12 != 8) return free(f), NULL;
    f->v = v, f->size = f->raw = n.size, at = n.stream;
    bool ok = true;
    if (n.flags & 0x20) {
        attribute about = {.name = "com.apple.decmpfs"}, fork = {.name = "com.apple.ResourceFork"};
        ok = attribute_of(v, id, &about) && about.size >= 16;
        if (ok) f->kind = (unsigned)le(about.data + 4, 4), f->size = le(about.data + 8, 8);
        free(about.data);
        ok = ok && f->kind && !(f->kind & 1) && records(v, id, XATTR, take_attribute, &fork) >= 0 && fork.there && !fork.data;
        at = fork.stream, f->raw = fork.size;
        free(fork.data);
    }
    ok = ok && (v->extents ? scan(v, v->extents, v->extents_direct, false, at, note_extent, f, 0) : records(v, at, EXTENT, note_extent, f)) >= 0 && f->raw && f->size && (!f->kind || places_of(f));
    if (ok) return f;
    volume_file_close(f);
    return NULL;
}

static const uint8_t *piece_of(volume_file *f, uint64_t n) {
    int old = 0;
    for (int i = 0; i < UNPACKED; i++) {
        if (f->kept[i].data && f->kept[i].n == n) return f->kept[i].used = ++f->turn, f->kept[i].data;
        if (f->kept[i].used < f->kept[old].used) old = i;
    }
    uint64_t from = f->place[2 * n], packed = f->place[2 * n + 1], want = f->size - n * STEP < STEP ? f->size - n * STEP : STEP;
    uint8_t *in = packed && packed <= 2 * STEP ? malloc((size_t)packed) : NULL, *out = in ? malloc(STEP) : NULL;
    bool ok = out && raw_read(f, from, in, (size_t)packed) && unfold(f->kind, in, (size_t)packed, out, (size_t)want);
    free(in);
    if (!ok) return free(out), NULL;
    free(f->kept[old].data);
    f->kept[old].data = out, f->kept[old].n = n, f->kept[old].used = ++f->turn;
    return out;
}

bool volume_file_read(void *file, uint64_t at, void *to, size_t n) {
    volume_file *f = file;
    if (!f->kind) return raw_read(f, at, to, n);
    if (at > f->size || n > f->size - at) return false;
    for (uint8_t *out = to; n;) {
        const uint8_t *data = piece_of(f, at / STEP);
        size_t in = (size_t)(at % STEP), some = STEP - in < n ? STEP - in : n;
        if (!data) return false;
        memcpy(out, data + in, some);
        out += some, at += some, n -= some;
    }
    return true;
}

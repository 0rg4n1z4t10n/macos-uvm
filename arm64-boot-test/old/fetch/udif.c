#include "udif.h"
#include <stdlib.h>
#include <string.h>

enum { KEPT = 128, LARGEST = 64 << 20 };
typedef struct { uint64_t at, size, from, packed; uint32_t kind; } chunk;
struct udif {
    piece_reader read;
    void *ctx;
    chunk *chunks;
    size_t count, room;
    uint64_t volume, turn;
    struct { size_t of; uint64_t used; uint8_t *data; } kept[KEPT];
};

static uint64_t be(const uint8_t *p, int n) {
    uint64_t v = 0;
    while (n--) v = v << 8 | *p++;
    return v;
}

static size_t unbase(const char *at, const char *end, uint8_t *out) {
    uint32_t v = 0;
    int bits = 0;
    size_t n = 0;
    for (; at < end; at++) {
        int c = *at, x = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '+' ? 62 : c == '/' ? 63 : -1;
        if (x < 0) continue;
        v = v << 6 | (uint32_t)x, bits += 6;
        if (bits >= 8) out[n++] = (uint8_t)(v >> (bits -= 8));
    }
    return n;
}

static bool add_table(udif *u, const uint8_t *b, size_t n, uint64_t fork) {
    if (n < 204 || memcmp(b, "mish", 4) || be(b + 200, 4) > (n - 204) / 40) return false;
    uint64_t first = be(b + 8, 8), data = fork + be(b + 24, 8);
    for (uint32_t i = (uint32_t)be(b + 200, 4); i--; b += 40) {
        const uint8_t *e = b + 204;
        chunk c = {(first + be(e + 8, 8)) * 512, be(e + 16, 8) * 512, data + be(e + 24, 8), be(e + 32, 8), (uint32_t)be(e, 4)};
        if (c.kind == 0x7ffffffe || c.kind == 0xffffffff || !c.size) continue;
        if (c.kind > 2 && (c.size > LARGEST || c.packed > LARGEST)) return false;
        if (u->count == u->room) {
            chunk *more = realloc(u->chunks, (u->room = u->room ? u->room * 2 : 4096) * sizeof c);
            if (!more) return false;
            u->chunks = more;
        }
        u->chunks[u->count++] = c;
    }
    return true;
}

static int by_at(const void *a, const void *b) { return ((const chunk *)a)->at < ((const chunk *)b)->at ? -1 : 1; }

void udif_close(udif *u) {
    if (!u) return;
    for (int i = 0; i < KEPT; i++) free(u->kept[i].data);
    free(u->chunks);
    free(u);
}

udif *udif_open(piece_reader image, void *ctx, uint64_t size) {
    udif *u = calloc(1, sizeof *u);
    uint8_t end[512], head[36];
    if (!u) return NULL;
    u->read = image, u->ctx = ctx;
    if (size < 512 || !image(ctx, size - 512, end, 512) || memcmp(end, "koly", 4)) return udif_close(u), NULL;
    uint64_t fork = be(end + 24, 8), at = be(end + 216, 8), n = be(end + 224, 8);
    char *text = n && n < LARGEST ? malloc(n + 1) : NULL;
    uint8_t *table = text ? malloc(n) : NULL;
    bool ok = table && image(ctx, at, text, n);
    if (ok) text[n] = 0;
    size_t tables = 0;
    uint64_t parts[64];
    char *p = ok ? strstr(text, "<key>blkx</key>") : NULL, *stop = p ? strstr(p, "</array>") : NULL;
    while (ok && p && stop && (p = strstr(p, "<key>Data</key>")) && p < stop) {
        char *a = strstr(p, "<data>"), *z = a ? strstr(a, "</data>") : NULL;
        ok = z && tables < 64;
        size_t got = ok ? unbase(a + 6, z, table) : 0;
        ok = ok && add_table(u, table, got, fork);
        if (ok) parts[tables++] = be(table + 8, 8) * 512;
        p = z;
    }
    free(text), free(table);
    ok = ok && u->count;
    if (ok) qsort(u->chunks, u->count, sizeof *u->chunks, by_at);
    for (size_t i = 0; ok && i < tables; i++) {
        u->volume = 0;
        if (udif_read(u, parts[i], head, sizeof head) && !memcmp(head + 32, "NXSB", 4)) return u->volume = parts[i], u;
    }
    return udif_close(u), NULL;
}

static const uint8_t *unpacked(udif *u, size_t i) {
    const chunk *c = &u->chunks[i];
    int old = 0;
    for (int k = 0; k < KEPT; k++) {
        if (u->kept[k].data && u->kept[k].of == i) return u->kept[k].used = ++u->turn, u->kept[k].data;
        if (u->kept[k].used < u->kept[old].used) old = k;
    }
    uint8_t *in = malloc(c->packed + 1), *out = malloc(c->size);
    bool ok = in && out && u->read(u->ctx, c->from, in, c->packed);
    if (ok) ok = c->kind == 0x80000007 ? piece_lzfse(out, c->size, in, c->packed) == c->size : c->kind == 0x80000005 && c->packed > 2 && piece_zlib(out, c->size, in + 2, c->packed - 2) == c->size;
    free(in);
    if (!ok) return free(out), NULL;
    free(u->kept[old].data);
    u->kept[old].data = out, u->kept[old].of = i, u->kept[old].used = ++u->turn;
    return out;
}

bool udif_read(void *of, uint64_t at, void *to, size_t n) {
    udif *u = of;
    uint8_t *out = to;
    at += u->volume;
    while (n) {
        size_t low = 0, high = u->count;
        while (low < high) {
            size_t mid = (low + high) / 2;
            if (u->chunks[mid].at <= at) low = mid + 1; else high = mid;
        }
        if (!low) return false;
        const chunk *c = &u->chunks[low - 1];
        uint64_t in = at - c->at;
        if (in >= c->size) return false;
        size_t some = n < c->size - in ? n : (size_t)(c->size - in);
        if (c->kind == 1) {
            if (!u->read(u->ctx, c->from + in, out, some)) return false;
        } else if (c->kind == 0 || c->kind == 2) {
            memset(out, 0, some);
        } else {
            const uint8_t *b = unpacked(u, low - 1);
            if (!b) return false;
            memcpy(out, b + in, some);
        }
        out += some, at += some, n -= some;
    }
    return true;
}

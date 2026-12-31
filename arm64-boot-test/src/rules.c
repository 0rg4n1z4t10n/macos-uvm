#define _GNU_SOURCE
#include "rules.h"
#include "../guest/rules.h"
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif

#define APPLES "/usr/lib/libsandbox.1.dylib"
/* What stands behind the path in the strings of libsystem_sandbox, in macOS 12 to 27, and nowhere else. */
static const char place[] = APPLES "\0%s\0sandbox_create_params";
_Static_assert(sizeof RULES_LIBRARY <= sizeof APPLES, "the new path is no longer than the old one");

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint32_t be32(const uint8_t *p) { return __builtin_bswap32(rd32(p)); }
static uint64_t rd64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

/* add x0, x9, x8, lsl #7; add x8, x0, #0x70; mov w9, #-1; ldadd w9, w8, [x8]; ldr w1, [x0, #0x54]: only in _dispatch_worker_thread2, the same from 11.0.1 to 12.6.1. */
static const uint32_t worker[] = {0x8b081d20, 0x9101c008, 0x12800009, 0xb8290108, 0xb9405401};
enum { WORKER_COUNTS = 3, ACQUIRE = 1 << 23 };

/* The checksum of the page at AT of the cache F in its code directory. */
static int sum_again(blob f, uint64_t at) {
    uint64_t s = rd64(f.data + 40), len = rd64(f.data + 48);
    if (s > f.len || len > f.len - s || len < 12 || be32(f.data + s) != 0xfade0cc0) return -1;
    uint32_t count = be32(f.data + s + 8), done = 0;
    for (uint64_t k = 0; k < count && 20 + k * 8 <= len; k++) {
        uint64_t o = be32(f.data + s + 16 + k * 8);
        if (o + 44 > len) return -1;
        uint8_t *d = f.data + s + o;
        if (be32(d) != 0xfade0c02) continue;
        uint32_t size = be32(d + 4), hashes = be32(d + 16), pages = be32(d + 28), limit = be32(d + 32);
        if (d[36] != 32 || d[37] != 2 || d[39] < 12 || d[39] > 16) return -1;
        uint64_t page = at >> d[39], from = page << d[39], n = 1ull << d[39];
        if (page >= pages || from >= limit || o + size > len || hashes + 32 * (page + 1) > size) return -1;
        if (n > limit - from) n = limit - from;
        sha256(f.data + from, n, d + hashes + 32 * page);
        done++;
    }
    return done ? 0 : -1;
}

/* N bytes of the cache F that a program sees at the address AT. */
static uint8_t *cache_at(blob f, uint64_t at, uint64_t n) {
    uint64_t list = rd32(f.data + 16), count = rd32(f.data + 20);
    for (uint64_t i = 0; i < count && list + 32 * (i + 1) <= f.len; i++) {
        const uint8_t *m = f.data + list + 32 * i;
        uint64_t from = rd64(m), size = rd64(m + 8), off = rd64(m + 16);
        if (at >= from && at - from < size && n <= size - (at - from) && off < f.len && at - from < f.len - off && n <= f.len - off - (at - from)) return f.data + off + (at - from);
    }
    return NULL;
}

/* The stub with which the library at the address IMAGE calls NAME, if nothing stands behind it. */
static uint8_t *empty_stub(blob f, uint64_t image, const char *name) {
    const uint8_t *h = cache_at(f, image, 32), *c, *symbols = NULL, *more = NULL, *stubs = NULL;
    uint64_t at = image + 32, link = 0;
    if (!h || rd32(h) != 0xfeedfacf) return NULL;
    for (uint32_t i = 0, n = rd32(h + 16); i < n && (c = cache_at(f, at, 8)); i++) {
        uint32_t kind = rd32(c), size = rd32(c + 4);
        if (size < 8 || !(c = cache_at(f, at, size))) return NULL;
        if (kind == 2 && size >= 24) symbols = c;
        if (kind == 11 && size >= 80) more = c;
        if (kind == 0x19 && size >= 72) {
            if (!strncmp((const char *)c + 8, "__LINKEDIT", 16)) link = rd64(c + 24) - rd64(c + 40);
            for (uint32_t k = 0; k < rd32(c + 64) && 72 + 80 * ((uint64_t)k + 1) <= size; k++) if (!strncmp((const char *)c + 72 + 80 * k, "__auth_stubs", 16)) stubs = c + 72 + 80 * k;
        }
        at += size;
    }
    if (!symbols || !more || !stubs || rd32(stubs + 72) != 16) return NULL;
    for (uint64_t i = 0, n = rd64(stubs + 40) / 16; i < n; i++) {
        const uint8_t *index = cache_at(f, link + rd32(more + 56) + 4 * (rd32(stubs + 68) + i), 4), *symbol, *text;
        if (!index || rd32(index) >= rd32(symbols + 12) || !(symbol = cache_at(f, link + rd32(symbols + 8) + 16 * (uint64_t)rd32(index), 16))) continue;
        if (!(text = cache_at(f, link + rd32(symbols + 16) + rd32(symbol), strlen(name) + 1)) || memcmp(text, name, strlen(name) + 1)) continue;
        uint64_t from = rd64(stubs + 32) + 16 * i;
        uint8_t *stub = cache_at(f, from, 16), *slot;
        /* adrp x17; add x17, x17, #n; ldr x16, [x17]; braa x16, x17 */
        if (!stub || (rd32(stub) & 0x9f00001f) != 0x90000011 || (rd32(stub + 4) & 0xffc003ff) != 0x91000231 || rd32(stub + 8) != 0xf9400230 || rd32(stub + 12) != 0xd71f0a11) return NULL;
        int64_t pages = (int64_t)((uint64_t)((rd32(stub) >> 5 & 0x7ffff) << 2 | (rd32(stub) >> 29 & 3)) << 43) >> 31;
        slot = cache_at(f, (from & ~0xfffull) + (uint64_t)pages + (rd32(stub + 4) >> 10 & 0xfff), 8);
        return slot && !rd64(slot) ? stub : NULL;
    }
    return NULL;
}
static uint8_t *shaders_stub(blob f) {
    static const char name[] = "/System/Library/Frameworks/CoreImage.framework/Versions/A/CoreImage";
    uint64_t list = rd32(f.data + 24), count = rd32(f.data + 28);
    for (uint64_t i = 0; i < count && list + 32 * (i + 1) <= f.len; i++) {
        uint64_t path = rd32(f.data + list + 32 * i + 24);
        if (path < f.len && f.len - path >= sizeof name && !memcmp(f.data + path, name, sizeof name)) return empty_stub(f, rd64(f.data + list + 32 * i), "_MPSSupportsMTLDevice");
    }
    return NULL;
}

int caches_change(uint8_t *disk, size_t len, int what, uint8_t (*hashes)[20], int room) {
    int files = 0;
    for (size_t h = 0; h + 4096 <= len; h += 4096) {
        if (memcmp(disk + h, "dyld_v1  arm64e", 16)) continue;
        uint64_t size = rd64(disk + h + 40) + rd64(disk + h + 48);
        if (size < 4096 || size > len - h) continue;
        blob f = {disk + h, size};
        bool changed = false;
        for (uint8_t *at = f.data, *p; what & CHANGE_RULES && (p = memmem(at, (size_t)(f.data + size - at), place, sizeof place)); at = p + 1) {
            memset(p, 0, sizeof APPLES);
            memcpy(p, RULES_LIBRARY, sizeof RULES_LIBRARY);
            for (const uint8_t *e = p; e <= p + sizeof APPLES; e += sizeof APPLES) if (sum_again(f, (uint64_t)(e - f.data))) return -1;
            changed = true;
        }
        for (uint8_t *at = f.data, *p; what & CHANGE_ORDER && (p = memmem(at, (size_t)(f.data + size - at), worker, sizeof worker)); at = p + 4) {
            uint32_t ordered = worker[WORKER_COUNTS] | ACQUIRE;
            if ((p - f.data) % 4) continue;
            memcpy(p + 4 * WORKER_COUNTS, &ordered, 4);
            if (sum_again(f, (uint64_t)(p + 4 * WORKER_COUNTS - f.data))) return -1;
            changed = true;
        }
        uint8_t *stub = what & CHANGE_SHADERS ? shaders_stub(f) : NULL;
        if (stub) {
            static const uint32_t no[] = {0x52800000, 0xd65f03c0}; /* mov w0, #0; ret */
            memcpy(stub, no, sizeof no);
            if (sum_again(f, (uint64_t)(stub - f.data))) return -1;
            changed = true;
        }
        if (changed && (files == room || cache_hash(f, hashes[files++]))) return -1;
        h += (size - 1) & ~4095ull;
    }
    return files;
}

blob rules_add(blob old, blob fresh) {
    blob out = {malloc(old.len + fresh.len + 1), 0};
    const rule *r;
    if (!out.data) return out;
    for (size_t at = 0; (r = rule_at(old.data, old.len, at)); at += r->len) if (rule_good(r)) memcpy(out.data + out.len, r, r->len), out.len += r->len;
    size_t before = out.len;
    for (size_t at = 0; (r = rule_at(fresh.data, fresh.len, at)); at += r->len)
        if (rule_good(r) && out.len + r->len <= RULES_KEPT_MOST && !rule_find(out.data, out.len, rule_text(r))) memcpy(out.data + out.len, r, r->len), out.len += r->len;
    if (out.len == before) free(out.data), out = (blob){NULL, 0};
    return out;
}

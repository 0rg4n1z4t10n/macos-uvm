#include "own.h"
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif
#include <stdlib.h>
#include <string.h>

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint32_t be32(const uint8_t *p) { return __builtin_bswap32(rd32(p)); }
static uint64_t rd64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

/* The hash of the signature that lies at AT. */
static int hash_at(blob m, uint64_t at, uint64_t len, uint8_t hash[20]) {
    if (at > m.len || len > m.len - at || len < 12 || be32(m.data + at) != 0xfade0cc0) return -1;
    const uint8_t *s = m.data + at;
    uint32_t count = be32(s + 8);
    for (uint64_t k = 0; k < count && 20 + k * 8 <= len; k++) {
        uint64_t o = be32(s + 12 + k * 8 + 4);
        if (be32(s + 12 + k * 8) != 0) continue;
        if (o + 40 > len || be32(s + o) != 0xfade0c02 || o + be32(s + o + 4) > len || s[o + 37] != 2) return -1;
        uint8_t full[32];
        sha256(s + o, be32(s + o + 4), full);
        memcpy(hash, full, 20);
        return 0;
    }
    return -1;
}

/* Library caches are signed too, but aren't programs: dyld's own, and those that Rosetta has translated. */
int cache_hash(blob f, uint8_t hash[20]) {
    if (f.len < 256) return -1;
    if (!memcmp(f.data, "dyld_v", 6)) return hash_at(f, rd64(f.data + 40), rd64(f.data + 48), hash);
    if (!memcmp(f.data, "AotCache", 8)) return hash_at(f, rd64(f.data + 72), rd64(f.data + 80), hash);
    return -1;
}

int code_hash(blob m, uint8_t hash[20]) {
    if (m.len < 32 || rd32(m.data) != 0xfeedfacf) return -1;
    size_t off = 32;
    for (uint32_t i = 0, n = rd32(m.data + 16); i < n && off + 16 <= m.len; i++) {
        uint32_t size = rd32(m.data + off + 4);
        if (size < 8) return -1;
        if (rd32(m.data + off) == 0x1d)
            return hash_at(m, rd32(m.data + off + 8), rd32(m.data + off + 12), hash);
        off += size;
    }
    return -1;
}

static blob part_for(blob f, uint32_t processor) {
    if (f.len >= 32 && rd32(f.data) == 0xfeedfacf) return rd32(f.data + 4) == processor ? f : (blob){NULL, 0};
    if (f.len < 8 || be32(f.data) != 0xcafebabe) return (blob){NULL, 0};
    for (uint64_t i = 0, n = be32(f.data + 4); i < n && 8 + 20 * (i + 1) <= f.len; i++) {
        const uint8_t *a = f.data + 8 + 20 * i;
        uint64_t at = be32(a + 8), len = be32(a + 12);
        if (be32(a) == processor && at + len <= f.len && len >= 32) return (blob){f.data + at, len};
    }
    return (blob){NULL, 0};
}

blob arm64_part(blob f) { return part_for(f, 0x0100000c); }
blob intel_part(blob f) { return part_for(f, 0x01000007); }

blob trust_add(blob c, const uint8_t hash[20]) {
    blob out = {NULL, 0};
    if (c.len < 24) return out;
    uint32_t version = rd32(c.data), n = rd32(c.data + 20);
    size_t entry = version == 1 ? 22 : version == 2 ? 24 : 0;
    if (!entry || 24 + (uint64_t)n * entry > c.len) return out;
    size_t used = 24 + n * entry, at = 24;
    while (at < used && memcmp(c.data + at, hash, 20) < 0) at += entry;
    if (at < used && !memcmp(c.data + at, hash, 20)) entry = 0;
    out.len = used + entry;
    out.data = calloc(1, out.len);
    memcpy(out.data, c.data, at);
    if (entry) memcpy(out.data + at, hash, 20), out.data[at + 20] = 2;
    memcpy(out.data + at + entry, c.data + at, used - at);
    n += entry != 0;
    memcpy(out.data + 20, &n, 4);
    return out;
}

blob trust_merge(blob a, blob b) {
    blob in[2] = {a, b}, out = {NULL, 0};
    uint32_t n[2], used[2] = {0, 0}, total = 0;
    size_t entry[2];
    for (int i = 0; i < 2; i++) {
        if (in[i].len < 24) return out;
        uint32_t version = rd32(in[i].data);
        n[i] = rd32(in[i].data + 20);
        entry[i] = version == 1 ? 22 : version == 2 ? 24 : 0;
        if (!entry[i] || 24 + (uint64_t)n[i] * entry[i] > in[i].len) return out;
    }
    out.data = calloc(1, 24 + (size_t)(n[0] + n[1]) * entry[0]);
    memcpy(out.data, a.data, 24);
    while (used[0] < n[0] || used[1] < n[1]) {
        const uint8_t *e[2] = {a.data + 24 + used[0] * entry[0], b.data + 24 + used[1] * entry[1]};
        int order = used[0] == n[0] ? 1 : used[1] == n[1] ? -1 : memcmp(e[0], e[1], 20), from = order > 0;
        memcpy(out.data + 24 + total++ * entry[0], e[from], from ? 22 : entry[0]);
        if (order <= 0) used[0]++;
        if (order >= 0) used[1]++;
    }
    memcpy(out.data + 20, &total, 4);
    out.len = 24 + total * entry[0];
    return out;
}

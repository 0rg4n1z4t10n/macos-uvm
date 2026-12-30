#include "card.h"
#include "corners.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif

/* Up to 11.3.1 the compiler has the name of the driver for Intel Macs. Apple's 11.4 has the same one under the new name, where the Metal file looks for it. */
#define OLD_COMPILER "/System/Library/Extensions/AppleParavirtGPUMetal.bundle/Contents/Resources/libAppleParavirtCompilerPlugin.dylib"

static uint32_t r32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint32_t big(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }

/* Where a page of the program FILE changed, its new checksum goes into the program's own list, so that the list's checksum stands for the changed file. */
static bool renew(uint8_t *file, const uint8_t *was, size_t size) {
    uint8_t *m = file;
    size_t length = size;
    bool ok = false;
    if (size > 8 && big(file) == 0xcafebabe) {
        m = NULL;
        for (uint32_t i = 0; i < big(file + 4) && 28 + 20 * (size_t)i <= size; i++) {
            const uint8_t *a = file + 8 + 20 * i;
            if (big(a) == 0x0100000c && big(a + 8) <= size && big(a + 12) <= size - big(a + 8)) m = file + big(a + 8), length = big(a + 12);
        }
    }
    if (!m || length < 32 || r32(m) != 0xfeedfacf) return false;
    size_t at = 32;
    uint32_t sign = 0, room = 0;
    for (uint32_t i = r32(m + 16); i-- && at + 16 <= length && r32(m + at + 4) >= 8; at += r32(m + at + 4)) if (r32(m + at) == 0x1d) sign = r32(m + at + 8), room = r32(m + at + 12);
    if (!sign || sign > length || room > length - sign || room < 64 || big(m + sign) != 0xfade0cc0) return false;
    uint8_t *s = m + sign;
    for (uint32_t i = 0; i < big(s + 8) && 20 + 8 * (size_t)i <= room; i++) {
        uint32_t o = big(s + 16 + 8 * i);
        if (o > room - 44 || big(s + o) != 0xfade0c02) continue;
        uint8_t *d = s + o;
        uint32_t hashes = big(d + 16), pages = big(d + 28), end = big(d + 32);
        if (big(d + 4) > room - o || end > length) return false;
        if (d[36] != 32 || d[37] != 2 || d[39] < 12 || d[39] > 14) continue;
        const size_t page = (size_t)1 << d[39];
        if (hashes > big(d + 4) || pages > (big(d + 4) - hashes) / 32) return false;
        for (uint32_t p = 0; p < pages && page * p < end; p++) {
            size_t from = page * p, n = end - from < page ? end - from : page;
            if (memcmp(m + from, was + (m - file) + from, n)) sha256(m + from, n, d + hashes + 32 * p);
        }
        ok = true;
    }
    return ok;
}

static bool cure(const char *path, char why[200]) {
    FILE *f = fopen(path, "rb");
    long size = f && !fseek(f, 0, SEEK_END) ? ftell(f) : 0;
    uint8_t *file = size > 0 && size < 1 << 26 ? malloc((size_t)size) : NULL, *was = file ? malloc((size_t)size) : NULL;
    if (f) rewind(f);
    bool ok = was && fread(file, 1, (size_t)size, f) == (size_t)size;
    if (f) fclose(f);
    if (!ok) snprintf(why, 200, "the card's Metal file can't be read");
    if (ok) memcpy(was, file, (size_t)size), ok = corners(file, (size_t)size, why);
    if (ok && !(ok = renew(file, was, (size_t)size))) snprintf(why, 200, "the card's Metal file has no list of checksums that we know");
    if (ok) {
        f = fopen(path, "wb");
        ok = f && fwrite(file, 1, (size_t)size, f) == (size_t)size;
        if (f) ok &= !fclose(f);
        if (!ok) snprintf(why, 200, "the card's Metal file can't be written");
    }
    free(file), free(was);
    return ok;
}

static bool out_of(cache_reader cache, void *ctx, const char *path, const char *to, const char *as, char why[200]) {
    char out[2048];
    uint8_t hash[20];
    if ((size_t)snprintf(out, sizeof out, "%s%s", to, as) >= sizeof out) return snprintf(why, 200, "the path is too long"), false;
    for (char *p = out + strlen(to) + 1; (p = strchr(p, '/')); p++) {
        *p = 0;
        if (mkdir(out, 0755) && errno != EEXIST) return snprintf(why, 200, "a folder can't be made"), false;
        *p = '/';
    }
    return lift(cache, ctx, path, out, hash, why);
}

bool card_files(const char *to, cache_reader cache, void *ctx, char why[200]) {
    char metal[2048];
    if ((size_t)snprintf(metal, sizeof metal, "%s%s", to, CARD_METAL) >= sizeof metal) return snprintf(why, 200, "the path is too long"), false;
    if (!cure(metal, why)) return false;
    if (!out_of(cache, ctx, CARD_COMPILER, to, CARD_COMPILER, why) && (strcmp(why, "it isn't in this cache") || !out_of(cache, ctx, OLD_COMPILER, to, CARD_COMPILER, why))) return false;
    return out_of(cache, ctx, CARD_SERIALIZER, to, CARD_SERIALIZER, why);
}

#include "disk.h"
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#include <compression.h>
#include <dispatch/dispatch.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif

#define NO(text) return *why = text, -1
#ifdef __APPLE__
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint64_t be64(const uint8_t *p) { return (uint64_t)be32(p) << 32 | be32(p + 4); }
#endif
static uint64_t le64(const uint8_t *p) { uint64_t v; return memcpy(&v, p, 8), v; }

static uint8_t *map(const char *path, bool write, size_t *n) {
    int f = open(path, write ? O_RDWR : O_RDONLY);
    struct stat s;
    void *p = f < 0 || fstat(f, &s) || !s.st_size ? MAP_FAILED : mmap(NULL, (size_t)s.st_size, PROT_READ | (write ? PROT_WRITE : 0), write ? MAP_SHARED : MAP_PRIVATE, f, 0);
    if (f >= 0) close(f);
    return p == MAP_FAILED ? NULL : (*n = (size_t)s.st_size, p);
}

#ifdef __APPLE__
enum { ZLIB = 0x80000005, LZFSE = 0x80000007, LZMA = 0x80000008 };
static size_t unpack(uint8_t *to, size_t room, const uint8_t *from, size_t n, uint32_t kind) {
    if (kind == ZLIB) return n > 2 ? compression_decode_buffer(to, room, from + 2, n - 2, NULL, COMPRESSION_ZLIB) : 0;
    return kind == LZFSE || kind == LZMA ? compression_decode_buffer(to, room, from, n, NULL, kind == LZFSE ? COMPRESSION_LZFSE : COMPRESSION_LZMA) : 0;
}

static int letter(int c) { return c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '+' ? 62 : c == '/' ? 63 : -1; }

void file_forget(int fd, uint64_t from, uint64_t to) {
    from = (from + 4095) & ~4095ull, to &= ~4095ull;
#ifdef F_PUNCHHOLE
    if (from < to) fcntl(fd, F_PUNCHHOLE, &(fpunchhole_t){.fp_offset = (off_t)from, .fp_length = (off_t)(to - from)});
#else
    (void)fd;
#endif
}

int disk_unpack(const char *in, const char *out, bool forget, const char **why) {
    size_t n;
    const uint8_t *d = map(in, false, &n), *end = d ? d + n - 512 : NULL;
    if (!d || n < 1024) NO("the image can't be read");
    if (memcmp(end, "koly", 4)) return munmap((void *)(uintptr_t)d, n), 1;
    const uint64_t data = be64(end + 0x18), list = be64(end + 0xd8), list_n = be64(end + 0xe0), sectors = be64(end + 0x1ec);
    if (list > n || list_n > n - list) NO("the image's list lies outside of it");
    int o = open(out, O_RDWR | O_CREAT | O_TRUNC, 0600);
    if (o < 0 || ftruncate(o, (off_t)(sectors * 512))) NO("the disk can't be written");
    const int used = forget ? open(in, O_RDWR) : -1;
    char *text = strndup((const char *)d + list, list_n), *p = text ? strstr(text, "<key>blkx</key>") : NULL, *stop = p ? strstr(p, "</array>") : NULL;
    if (!stop) NO("the image has no list of blocks");
    __block atomic_int bad = 0;
    dispatch_group_t g = dispatch_group_create();
    dispatch_semaphore_t slots = dispatch_semaphore_create(8);
    while ((p = strstr(p, "<data>")) && p < stop) {
        char *last = strstr(p += 6, "</data>");
        uint8_t *t = calloc(1, (size_t)(last - p) + 256);
        size_t got = 0;
        uint32_t acc = 0;
        for (int bits = 0; p < last; p++) {
            int q = letter(*p);
            if (q < 0) continue;
            acc = acc << 6 | (uint32_t)q, bits += 6;
            if (bits >= 8) bits -= 8, t[got++] = (uint8_t)(acc >> bits);
        }
        if (got < 204 || memcmp(t, "mish", 4)) { free(t); continue; }
        const uint64_t first = be64(t + 8), base = be64(t + 24);
        for (uint32_t i = 0, runs = be32(t + 200); i < runs && 204 + 40 * (uint64_t)i + 40 <= got; i++) {
            const uint8_t *r = t + 204 + 40 * i;
            const uint32_t kind = be32(r);
            const uint64_t at = (first + be64(r + 8)) * 512, len = be64(r + 16) * 512, from = data + base + be64(r + 24), size = be64(r + 32);
            if (kind == 0xffffffff || kind == 0x7ffffffe || kind == 0 || kind == 2 || !len) continue;
            if (from > n || size > n - from || len > 1ull << 32) { bad = 1; continue; }
            dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
            dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{
                if (kind == 1) {
                    for (uint64_t q = 0; q < size; q += 1 << 26) {
                        size_t m = size - q < 1 << 26 ? size - q : 1 << 26;
                        if (pwrite(o, d + from + q, m, (off_t)(at + q)) != (ssize_t)m) bad = 1;
                    }
                } else {
                    uint8_t *b = malloc(len);
                    if (!b || unpack(b, len, d + from, size, kind) != len || pwrite(o, b, len, (off_t)at) != (ssize_t)len) bad = 1;
                    free(b);
                }
                if (used >= 0) file_forget(used, from, from + size);
                dispatch_semaphore_signal(slots);
            });
        }
        free(t);
    }
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    free(text);
    munmap((void *)(uintptr_t)d, n);
    if (used >= 0) close(used);
    if (close(o) || bad) NO("a piece of the image can't be unpacked or written");
    return 0;
}

int chunks_unpack(const char *in, const char *out, const char **why) {
    size_t n;
    const uint8_t *d = map(in, false, &n), *p = d + 12, *end = d + n;
    if (!d || n < 28) NO("the archive can't be read");
    if (memcmp(d, "pbz", 3)) return 1;
    const uint64_t most = be64(d + 4);
    if (most > 1 << 30) NO("the archive's pieces are too large");
    uint8_t *t = malloc(most);
    FILE *o = fopen(out, "w");
    compression_algorithm kind = d[3] == 'e' ? COMPRESSION_LZFSE : d[3] == 'x' ? COMPRESSION_LZMA : d[3] == '4' ? COMPRESSION_LZ4 : COMPRESSION_ZLIB;
    bool bad = !t || !o;
    while (!bad && end - p >= 16) {
        const uint64_t raw = be64(p), size = be64(p + 8);
        p += 16;
        if (raw > most || size > (uint64_t)(end - p)) { bad = true; break; }
        bad = raw == size ? fwrite(p, 1, raw, o) != raw : compression_decode_buffer(t, raw, p, size, NULL, kind) != raw || fwrite(t, 1, raw, o) != raw;
        p += size;
    }
    if (o && fclose(o)) bad = true;
    free(t);
    munmap((void *)(uintptr_t)d, n);
    if (bad) NO("the archive can't be unpacked");
    return 0;
}
#endif

int disk_bare(const char *path, const char **why) {
    uint8_t head[8], table[16384], magic[4];
    int f = open(path, O_RDWR);
    if (f < 0 || pread(f, head, 8, 512) != 8) NO("the disk can't be read");
    if (memcmp(head, "EFI PART", 8)) return close(f), 0;
    uint64_t from = 0, size = 0;
    if (pread(f, table, sizeof table, 1024) != sizeof table) NO("the disk's partitions can't be read");
    for (int i = 0; i < 128 && !size; i++) {
        uint64_t a = le64(table + 128 * i + 32), b = le64(table + 128 * i + 40);
        if (a && b >= a && pread(f, magic, 4, (off_t)(a * 512 + 32)) == 4 && !memcmp(magic, "NXSB", 4)) from = a * 512, size = (b - a + 1) * 512;
    }
    if (!size) NO("the disk has no APFS partition");
    uint8_t *b = malloc(1 << 23);
    for (uint64_t at = 0; at < size;) {
        size_t want = size - at < 1 << 23 ? size - at : 1 << 23;
        ssize_t n = pread(f, b, want, (off_t)(from + at));
        if (n <= 0 || pwrite(f, b, (size_t)n, (off_t)at) != n) return free(b), close(f), *why = "the disk's APFS partition can't be moved", -1;
        at += (uint64_t)n;
    }
    free(b);
    if (ftruncate(f, (off_t)size) || close(f)) NO("the disk can't be cut");
    return 0;
}

static uint64_t apfs_sum(const uint8_t *b) {
    uint64_t a = 0, c = 0;
    for (int i = 2; i < 1024; i++) {
        uint32_t w;
        memcpy(&w, b + 4 * i, 4);
        a = (a + w) % 0xffffffff, c = (c + a) % 0xffffffff;
    }
    uint64_t lo = 0xffffffff - (a + c) % 0xffffffff, hi = 0xffffffff - (a + lo) % 0xffffffff;
    return hi << 32 | lo;
}

static int change_volume(const char *path, const char *name, size_t at, const void *bytes, size_t len, const char **why) {
    size_t n;
    uint8_t *d = map(path, true, &n), *best = NULL;
    if (!d) NO("the disk can't be opened");
    for (size_t o = 0; o + 4096 <= n; o += 4096) {
        uint8_t *b = d + o;
        if (memcmp(b + 32, "APSB", 4) || (name && strncmp((char *)b + 0x2c0, name, 256)) || le64(b) != apfs_sum(b)) continue;
        if (!best || le64(b + 16) >= le64(best + 16)) best = b;
    }
    if (!best) return munmap(d, n), *why = "the disk has no such volume", -1;
    memcpy(best + at, bytes, len);
    uint64_t sum = apfs_sum(best);
    memcpy(best, &sum, 8);
    int bad = msync(d, n, MS_SYNC);
    munmap(d, n);
    if (bad) NO("the volume can't be written");
    return 0;
}

int disk_group(const char *path, const uint8_t group[16], const char **why) { return change_volume(path, NULL, 0x3f0, group, 16, why); }
int disk_role(const char *path, const char *name, uint16_t role, const char **why) { return change_volume(path, name, 0x3c4, &role, 2, why); }

char *find_certificate(const char *file, const uint8_t sum[32]) {
    static const char letters[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    size_t n;
    const uint8_t *d = map(file, false, &n);
    char *text = NULL;
    for (size_t i = 0; d && i + 8 < n && !text; i++) {
        uint8_t is[32];
        if (d[i] != 0x30 || d[i + 1] != 0x82 || d[i + 4] != 0x30 || d[i + 5] != 0x82) continue;
        size_t len = 4 + ((size_t)d[i + 2] << 8 | d[i + 3]);
        if (len > n - i || (sha256(d + i, len, is), memcmp(is, sum, 32))) continue;
        char *o = text = malloc(len * 4 / 3 + len / 48 + 80);
        o += sprintf(o, "-----BEGIN CERTIFICATE-----\n");
        for (size_t k = 0; k < len; k += 3) {
            uint32_t v = (uint32_t)d[i + k] << 16 | (k + 1 < len ? (uint32_t)d[i + k + 1] << 8 : 0) | (k + 2 < len ? d[i + k + 2] : 0);
            *o++ = letters[v >> 18], *o++ = letters[v >> 12 & 63], *o++ = k + 1 < len ? letters[v >> 6 & 63] : '=', *o++ = k + 2 < len ? letters[v & 63] : '=';
            if (k % 48 == 45 || k + 3 >= len) *o++ = '\n';
        }
        strcpy(o, "-----END CERTIFICATE-----\n");
    }
    if (d) munmap((void *)(uintptr_t)d, n);
    return text;
}

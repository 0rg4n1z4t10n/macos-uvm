#include "shorten.h"
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define SHA256_CTX CC_SHA256_CTX
#define SHA256_Init CC_SHA256_Init
#define SHA256_Update(c, p, n) CC_SHA256_Update(c, p, (CC_LONG)(n))
#define SHA256_Final CC_SHA256_Final
#else
#define OPENSSL_SUPPRESS_DEPRECATED
#include <openssl/sha.h>
#endif
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/firmware/kctrim.h>

#ifndef LIST_CODE
#error "LIST_CODE has to be a checksum of this file and of kctrim.c (build.sh)"
#endif
#define PAGE 0x4000ull
#define ALIGN(v, a) (((v) + (a)-1) & ~((uint64_t)(a)-1))

/* What a description may wait for, and drivers whose descriptions all go. The first match counts. */
static const struct { const char *begins; bool driver; } without[] = {
    {"IOUSB", false}, {"AppleUSB", false}, {"AppleEmbeddedUSB", false}, {"com_apple_driver_AppleUSB", false},
    {"IOBluetooth", false}, {"AppleBluetooth", false}, {"com.apple.driver.AppleBluetooth", true},
    {"com.apple.driver.AppleTopCase", true}, {"com.apple.driver.AppleUSBTopCaseDriver", true},
};

typedef struct { uint64_t off, len, seg_len; } place;
typedef struct { char code[64]; uint8_t kernel[32]; uint64_t off, len, was, now; } tail;

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t rd64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

static bool find_list(blob k, place *at, uint64_t *header) {
    if (k.len < 32 || rd32(k.data) != 0xfeedfacf || rd32(k.data + 20) > k.len - 32) return false;
    uint64_t lo = ~0ull, end = 32 + (uint64_t)rd32(k.data + 20);
    bool found = false;
    *header = end;
    for (uint64_t off = 32, i = 0, n = rd32(k.data + 16); i < n; i++, off += rd32(k.data + off + 4)) {
        if (off + 8 > end || rd32(k.data + off + 4) < 8 || rd32(k.data + off + 4) > end - off) return false;
        const uint8_t *c = k.data + off;
        if (rd32(c) != 0x19 || rd32(c + 4) < 72) continue;
        if (rd64(c + 32) && rd64(c + 24) < lo) lo = rd64(c + 24);
        if (strncmp((const char *)c + 8, "__PRELINK_INFO", 16) || rd32(c + 4) < 152 || rd32(c + 64) < 1) continue;
        if (strncmp((const char *)c + 72, "__info", 16)) return false;
        *at = (place){rd64(c + 72 + 32), rd64(c + 72 + 40), ALIGN(rd64(c + 32), PAGE)};
        found = at->off == rd64(c + 24) && at->len <= rd64(c + 48) && at->len <= rd64(c + 32) && !(at->off % PAGE);
    }
    if (found) at->off -= lo;
    return found;
}

static void hash_header(blob k, uint64_t header, uint8_t out[32]) {
    SHA256_CTX c;
    SHA256_Init(&c);
    SHA256_Update(&c, k.data, header);
    SHA256_Final(out, &c);
}

bool list_name(blob k, char name[64]) {
    place at;
    uint64_t header;
    uint8_t h[32];
    SHA256_CTX c;
    if (!find_list(k, &at, &header)) return false;
    hash_header(k, header, h);
    SHA256_Init(&c);
    SHA256_Update(&c, h, sizeof h);
    SHA256_Update(&c, LIST_CODE, sizeof LIST_CODE);
    SHA256_Final(h, &c);
    char hex[33];
    for (int i = 0; i < 16; i++) snprintf(hex + 2 * i, 3, "%02x", h[i]);
    snprintf(name, 64, "kernel-list-%s.raw", hex);
    return true;
}

static bool begins(const char *s, size_t len, const char *with) { return s && strlen(with) <= len && !memcmp(s, with, strlen(with)); }

static int may_go(void *ctx, enum kc_trim_what what, const char *bundle, size_t bundle_len, const char *name, size_t name_len) {
    if (what == KC_TRIM_KEY) return 1;
    if (what != KC_TRIM_PERSONALITY) return 0;
    for (size_t i = 0; i < sizeof without / sizeof *without; i++)
        if (without[i].driver ? begins(bundle, bundle_len, without[i].begins) : begins(name, name_len, without[i].begins)) return 1;
    return 0;
}

static bool write_all(int fd, const void *p, size_t n) {
    for (ssize_t w; n; p = (const char *)p + w, n -= (size_t)w)
        if ((w = write(fd, p, n)) <= 0) return false;
    return true;
}

int list_make(blob k, const uint8_t *placed, const char *path, list_size *size) {
    place at;
    uint64_t header;
    if (!find_list(k, &at, &header)) return -1;
    uint8_t *copy = calloc(1, at.seg_len + PAGE);
    if (!copy) return -1;
    memcpy(copy, placed + at.off, at.seg_len);
    tail t = {.off = at.off, .len = at.seg_len, .was = strnlen((char *)copy, at.len)};
    t.now = kc_trim_prelink_info((char *)copy, at.len, may_go, NULL);
    snprintf(t.code, sizeof t.code, "%s", LIST_CODE);
    hash_header(k, header, t.kernel);
    memcpy(copy + at.seg_len, &t, sizeof t);
    char temporary[4096];
    snprintf(temporary, sizeof temporary, "%s.%d", path, getpid());
    int fd = t.now < t.was ? open(temporary, O_WRONLY | O_CREAT | O_TRUNC, 0444) : -1;
    bool ok = fd >= 0 && write_all(fd, copy, at.seg_len + PAGE);
    if (fd >= 0 && close(fd)) ok = false;
    if (ok) ok = !rename(temporary, path);
    if (!ok) unlink(temporary);
    free(copy);
    *size = (list_size){t.now, t.was};
    return ok ? 0 : -1;
}

const char *list_map(blob k, const char *path, uint8_t *placed) {
    place at;
    uint64_t header;
    uint8_t h[32];
    tail t;
    struct stat st;
    if (!find_list(k, &at, &header)) return "this kernel has no list of drivers";
    int fd = open(path, O_RDONLY);
    if (fd < 0) return "the shorter list isn't there";
    const char *wrong = NULL;
    hash_header(k, header, h);
    if (fstat(fd, &st) || st.st_size != (off_t)(at.seg_len + PAGE) || pread(fd, &t, sizeof t, (off_t)at.seg_len) != sizeof t || strncmp(t.code, LIST_CODE, sizeof t.code) || memcmp(t.kernel, h, 32) ||
        t.off != at.off || t.len != at.seg_len)
        wrong = "the shorter list is another kernel's or damaged";
    else if (mmap(placed + at.off, at.seg_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0) == MAP_FAILED)
        wrong = "the shorter list can't be mapped";
    close(fd);
    return wrong;
}

#include "words.h"
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t rd64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

static uint64_t place_of(const uint8_t *k, size_t n, uint64_t va, uint64_t len) {
    uint64_t o = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && o + 72 <= n; i++, o += rd32(k + o + 4)) {
        uint64_t at = rd64(k + o + 24), from = rd64(k + o + 40), size = rd64(k + o + 48);
        if (rd32(k + o) == 0x19 && va >= at && va - at + len <= size && from + (va - at) + len <= n) return from + (va - at);
    }
    return 0;
}

/* The address of a function by its name in the list of one part of the kernel. */
static uint64_t function(const uint8_t *k, size_t n, const char *part, const char *name) {
    uint64_t o = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && o + 32 <= n; i++, o += rd32(k + o + 4)) {
        if (rd32(k + o) != 0x80000035 || o + rd32(k + o + 24) >= n || strcmp((const char *)k + o + rd32(k + o + 24), part)) continue;
        const uint64_t head = rd64(k + o + 16);
        uint64_t p = head + 32;
        for (uint32_t j = 0; head + 32 <= n && j < rd32(k + head + 16) && p + 24 <= n; j++, p += rd32(k + p + 4)) {
            if (rd32(k + p) != 2) continue;
            const uint64_t list = rd32(k + p + 8), count = rd32(k + p + 12), names = rd32(k + p + 16);
            for (uint64_t e = list; e + 16 <= n && e < list + 16 * count; e += 16)
                if (rd64(k + e + 8) && names + rd32(k + e) < n && !strcmp((const char *)k + names + rd32(k + e), name)) return rd64(k + e + 8);
        }
    }
    return 0;
}

static bool calls(uint32_t word, uint64_t from, uint64_t to) { return word >> 26 == 0x25 && (word & 0x3ffffff) == ((to - from) >> 2 & 0x3ffffff); }

void full_words(const uint8_t *k, size_t n, char *to, size_t room) {
    enum { FAR = 1600 };
    const char *part = "com.apple.security.AppleImage4";
    *to = 0;
    if (n < 4096 || rd32(k) != 0xfeedfacf) return;
    const uint64_t start = function(k, n, part, "__ZN11AppleImage45startEP9IOService"), locks = function(k, n, part, "__img4_nonce_manager_lockdown"), commits = function(k, n, part, "__img4_nonce_manager_commit"),
                   there = function(k, n, "com.apple.kernel", "__ZN16IOPlatformExpert23registerNVRAMControllerEP17IONVRAMController"), at = start ? place_of(k, n, start, FAR) : 0;
    if (!at || !locks || !commits || !there) return;
    for (uint64_t p = 0; p + 12 <= FAR; p += 4)
        if (calls(rd32(k + at + p), start + p, locks) && calls(rd32(k + at + p + 8), start + p + 8, commits)) {
            const uint32_t call = 0x94000000 | ((uint32_t)((there - start - p - 8) >> 2) & 0x3ffffff);
            snprintf(to, room, "%#llx:aa1f03e1,%#llx:%08x", (unsigned long long)(start + p + 4), (unsigned long long)(start + p + 8), call);
            return;
        }
}

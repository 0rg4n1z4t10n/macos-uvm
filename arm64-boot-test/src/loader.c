#define _GNU_SOURCE
#include "loader.h"
#include "dt.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PAGE 0x4000ull
#define L2 0x2000000ull
#define ALIGN(v, a) (((v) + (a)-1) & ~((uint64_t)(a)-1))
#define FAIL(...) return snprintf(out->error, sizeof out->error, __VA_ARGS__), -1

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t rd64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

static int der(const uint8_t **p, const uint8_t *end, uint8_t *tag, const uint8_t **val, size_t *len) {
    if (end - *p < 2) return -1;
    *tag = *(*p)++;
    size_t l = *(*p)++;
    if (l & 0x80) {
        unsigned n = l & 0x7f;
        if (n > 8 || (size_t)(end - *p) < n) return -1;
        for (l = 0; n--;) l = l << 8 | *(*p)++;
    }
    if (l > (size_t)(end - *p)) return -1;
    *val = *p;
    *len = l;
    *p += l;
    return 0;
}

int im4p_payload(blob in, blob *payload, char type[5], int *lzfse, size_t *raw_size) {
    const uint8_t *p = in.data, *end = in.data + in.len, *v;
    uint8_t tag;
    size_t l;
    *lzfse = 0;
    *raw_size = 0;
    memset(type, 0, 5);
    if (der(&p, end, &tag, &v, &l) || tag != 0x30) return -1;
    p = v;
    end = v + l;
    if (der(&p, end, &tag, &v, &l) || l != 4 || memcmp(v, "IM4P", 4)) return -1;
    if (der(&p, end, &tag, &v, &l) || l != 4) return -1;
    memcpy(type, v, 4);
    if (der(&p, end, &tag, &v, &l)) return -1;
    if (der(&p, end, &tag, &v, &l) || tag != 0x04) return -1;
    payload->data = (uint8_t *)v;
    payload->len = l;
    if (l >= 4 && !memcmp(v, "bvx", 3)) *lzfse = 1;
    while (p < end && !der(&p, end, &tag, &v, &l)) {
        if (tag != 0x30) continue;
        const uint8_t *q = v, *qe = v + l;
        if (der(&q, qe, &tag, &v, &l) || der(&q, qe, &tag, &v, &l) || tag != 0x02) continue;
        size_t n = 0;
        for (size_t i = 0; i < l; i++) n = n << 8 | v[i];
        *raw_size = n;
    }
    return 0;
}

#define MH_FILESET 12
#define LC_SEGMENT_64 0x19
#define LC_UNIXTHREAD 0x5
#define LC_UUID 0x1b
#define LC_FILESET_ENTRY 0x80000035u

static void entry_range(const uint8_t *k, size_t klen, uint64_t fileoff, uint64_t slide, uint64_t *lo, uint64_t *hi) {
    *lo = *hi = 0;
    if (fileoff + 32 > klen || rd32(k + fileoff) != 0xfeedfacf) return;
    uint32_t n = rd32(k + fileoff + 16);
    uint64_t off = fileoff + 32;
    for (uint32_t i = 0; i < n && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        if (rd32(k + off) != LC_SEGMENT_64 || strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16)) continue;
        *lo = rd64(k + off + 24) + slide;
        *hi = *lo + rd64(k + off + 32);
    }
}

/* The address of a function in one entry of the kernel collection, 0 if it has no such symbol. */
static uint64_t symbol_in(const uint8_t *k, size_t klen, uint64_t fileoff, const char *name) {
    if (fileoff + 32 > klen) return 0;
    uint64_t off = fileoff + 32;
    for (uint32_t i = 0, n = rd32(k + fileoff + 16); i < n && off + 24 <= klen; i++, off += rd32(k + off + 4)) {
        if (rd32(k + off) != 2) continue;
        uint64_t syms = rd32(k + off + 8), count = rd32(k + off + 12), strs = rd32(k + off + 16), size = rd32(k + off + 20);
        if (syms + count * 16 > klen || strs + size > klen) return 0;
        for (uint64_t s = syms; s < syms + count * 16; s += 16) {
            uint32_t at = rd32(k + s);
            if (at < size && !strncmp((const char *)k + strs + at, name, size - at) && (k[s + 4] & 0xe) == 0xe) return rd64(k + s + 8);
        }
    }
    return 0;
}

/* The place in the file of a function's first LEN bytes and its address VA, 0 if they aren't there. */
static uint64_t code_of(const uint8_t *k, size_t klen, uint64_t fileoff, const char *name, uint64_t len, uint64_t *va) {
    uint64_t off = 32;
    if (!(*va = symbol_in(k, klen, fileoff, name))) return 0;
    for (uint32_t i = 0, n = rd32(k + 16); i < n && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t sva = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) == LC_SEGMENT_64 && *va >= sva && *va - sva + len <= fs && fo + (*va - sva) + len <= klen) return fo + (*va - sva);
    }
    return 0;
}

/* The key store's data is kept by a part of a real Mac's disk. The virtual platform's driver loads and saves it there, and waits for that part without a limit. Finds
 * both functions and the kernel's sleep, which storage_answers_late() needs. */
static void find_storage(const uint8_t *k, size_t klen, uint64_t fileoff, const char *entry, uint64_t lo, boot_layout *out) {
    uint64_t *found = out->storage_va, va;
    if (!strcmp(entry, "com.apple.kernel")) {
        if (code_of(k, klen, fileoff, "_IOSleep", 4, &va)) found[2] = va - lo + out->kc_va;
    } else if (!strcmp(entry, "com.apple.driver.AppleVirtualPlatform")) {
        if (code_of(k, klen, fileoff, "__ZN24AppleVirtualPlatformXART4loadEv", 28, &va)) found[0] = va - lo + out->kc_va;
        if (code_of(k, klen, fileoff, "__ZN24AppleVirtualPlatformXART4saveEv", 12, &va)) found[1] = va - lo + out->kc_va;
    }
}

/* The clock driver takes its number from the first network card and gives further cards a second to come. The window server's and the login's start wait for that. This finds
 * the instruction with the upper half of that second, the only one in the driver that is followed by a call. */
static void find_clock(const uint8_t *k, size_t klen, uint64_t fileoff, uint64_t lo, boot_layout *out) {
    uint64_t off = fileoff + 32, found = 0;
    if (off > klen) return;
    for (uint32_t i = 0, n = rd32(k + fileoff + 16); i < n && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16) || fo > klen || fs > klen - fo) continue;
        for (uint64_t at = 0; at + 12 <= fs; at += 4) {
            uint32_t w = rd32(k + fo + at), to = w & 31;
            if (w != (0x52800000 | 0xca00 << 5 | to) || rd32(k + fo + at + 4) != (0x72a00000 | 0x3b9a << 5 | to) || rd32(k + fo + at + 8) >> 26 != 0x25) continue;
            if (found) return;
            found = va + at + 4;
        }
    }
    if (found) out->clock_va = found - lo + out->kc_va;
}

/* 0.05 ms are left of the second. */
bool clock_waits_no_second(uint8_t *ram, const boot_layout *l) {
    if (l->clock_va) *(uint32_t *)(ram + (l->clock_va - l->virt_base)) = 0xd503201f; /* nop */
    return l->clock_va != 0;
}

/* The graphics driver of macOS 11 counts the memory of a picture that programs share twice when it takes it into use, once in reserve_sysmem_wired and once itself, and takes it off once. So
 * each use leaves the picture's size in the count, and at a third of the VM's memory the driver refuses every job of every program: windows stay empty until the VM ends. The second time is
 * the only atomic addition in the function. Apple's later drivers don't have it. */
void find_counted_twice(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    enum { LENGTH = 0x58 };
    uint64_t va = 0, at = 0, found = 0, off = 32;
    for (uint32_t i = 0; !at && i < rd32(k + 16) && off + 32 <= klen; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == LC_FILESET_ENTRY) at = code_of(k, klen, rd64(k + off + 16), "__ZN25AppleParavirtMapperMemory4wireEv", LENGTH, &va);
    for (uint64_t i = 4; at && i < LENGTH; i += 4) {
        uint32_t w = rd32(k + at + i), before = rd32(k + at + i - 4);
        if ((w & 0xfffffc00) == 0xd65f0c00 || w == 0xd65f03c0) break;
        if ((w & 0xff20fc00) != 0xf8200000 || (before & 0xffc00000) != 0x91000000 || (before & 31) != (w >> 5 & 31)) continue;
        if (found) return;
        found = va + i;
    }
    if (found) out->counted_va = found - lo + out->kc_va;
}

bool pictures_counted_once(uint8_t *ram, const boot_layout *l) {
    if (l->counted_va) *(uint32_t *)(ram + (l->counted_va - l->virt_base)) = 0xd503201f; /* nop */
    return l->counted_va != 0;
}

/* Makes the driver say "nothing stored" after MS milliseconds, and "saved" at once. If it says the first too early, process 1 stops in AppleImage4. */
bool storage_answers_late(uint8_t *ram, const boot_layout *l, uint16_t ms) {
    if (!l->storage_va[0] || !l->storage_va[1] || !l->storage_va[2]) return false;
    const uint32_t load[] = {0xd503237f,                                                                 /* pacibsp */
                             0xa9bf7bfd,                                                                 /* stp x29, x30, [sp, #-16]! */
                             0x52800000 | (uint32_t)ms << 5,                                             /* mov w0, #ms */
                             0x94000000 | ((uint32_t)((l->storage_va[2] - l->storage_va[0] - 12) >> 2) & 0x3ffffff), /* bl IOSleep */
                             0x52800000,                                                                 /* mov w0, #0 */
                             0xa8c17bfd,                                                                 /* ldp x29, x30, [sp], #16 */
                             0xd65f0fff};                                                                /* retab */
    const uint32_t save[] = {0xd503245f /* bti c */, 0x52800000, 0xd65f03c0 /* ret */};
    memcpy(ram + (l->storage_va[0] - l->virt_base), load, sizeof load);
    memcpy(ram + (l->storage_va[1] - l->virt_base), save, sizeof save);
    return true;
}

/* An exported function that begins by loading the kind of system. */
static void find_variant(const uint8_t *k, size_t klen, uint64_t fileoff, uint64_t lo, boot_layout *out) {
    uint64_t va, page[32] = {0}, at = code_of(k, klen, fileoff, "_os_variant_has_internal_diagnostics", 64, &va);
    for (uint64_t i = 0; at && i < 64; i += 4) {
        uint32_t w = rd32(k + at + i), from = w >> 5 & 31;
        if ((w & 0x9f000000) == 0x90000000) page[w & 31] = ((va + i) & ~0xfffull) + (uint64_t)((int64_t)((uint64_t)((w >> 5 & 0x7ffff) << 2 | (w >> 29 & 3)) << 43) >> 31);
        else if ((w & 0xffc00000) == 0x91000000 && page[from]) page[w & 31] = page[from] + (w >> 10 & 0xfff);
        else if ((w & 0x3fc00000) == 0x39400000 && page[from]) {
            uint64_t to = page[from] + ((uint64_t)(w >> 10 & 0xfff) << (w >> 30));
            if (to - lo < out->kc_size) out->variant_va = (to & ~7ull) - lo + out->kc_va;
            return;
        }
    }
}

bool not_recovery(uint8_t *ram, const boot_layout *l) {
    uint64_t *kind = l->variant_va ? (uint64_t *)(ram + (l->variant_va - l->virt_base)) : NULL;
    if (!kind || *kind >> 60 != 7 || (*kind >> 28 & 15) != 15) return false;
    *kind = (*kind & ~(3ull << 18)) | 2ull << 18;
    return true;
}

/* At each start Image4 writes about ten settings, whether or not the store holds them, and polls every 10 ms for the end of each write. In its storageWrite
 * this finds the constant argument of the first call that has one, which is that sleep. */
static void find_nonce_sleep(const uint8_t *k, size_t klen, uint64_t fileoff, uint64_t lo, boot_layout *out) {
    uint64_t va, at = code_of(k, klen, fileoff, "_storageWrite", 0x200, &va);
    if (!at) return;
    for (uint64_t i = 0; i < 0x200; i += 4) {
        uint32_t w = rd32(k + at + i);
        if (w == 0xd65f0fff || w == 0xd65f03c0) return;
        if ((w & 0xffe0001f) != 0x52800000 || (w >> 5 & 0xffff) == 0 || (w >> 5 & 0xffff) > 1000) continue;
        if ((rd32(k + at + i + 4) & 0xfc000000) != 0x94000000) continue;
        out->sleep_ms = w >> 5 & 0xffff;
        out->sleep_va = va - lo + out->kc_va + i;
        return;
    }
}

/* Where code of the kernel takes the address of a text: P is its offset in the segment whose file offset, size and address are given. */
typedef struct { uint64_t p, va, fo, fs; } text_use;

static bool find_use(const uint8_t *k, size_t klen, const char *words, text_use *u) {
    const char *text = memmem(k, klen, words, strlen(words));
    if (!text) return false;
    while (text > (const char *)k && text[-1]) text--;
    uint64_t at = (uint64_t)((const uint8_t *)text - k), text_va = 0, off = 32;
    uint32_t n = rd32(k + 16);
    for (uint32_t i = 0; i < n && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t fo = rd64(k + off + 40);
        if (rd32(k + off) == LC_SEGMENT_64 && at - fo < rd64(k + off + 48)) text_va = rd64(k + off + 24) + at - fo;
    }
    off = 32;
    for (uint32_t i = 0; text_va && i < n && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || !(rd32(k + off + 60) & 4) || fo > klen || fs > klen - fo) continue;
        for (uint64_t p = 0; p + 8 <= fs; p += 4) {
            uint32_t a = rd32(k + fo + p), b = rd32(k + fo + p + 4);
            if ((a & 0x9f000000) != 0x90000000 || (b & 0xffc00000) != 0x91000000 || (b >> 5 & 31) != (a & 31)) continue;
            int64_t page = (int64_t)((uint64_t)((a >> 5 & 0x7ffff) << 2 | (a >> 29 & 3)) << 43) >> 31;
            if (((va + p) & ~0xfffull) + (uint64_t)page + (b >> 10 & 0xfff) != text_va) continue;
            *u = (text_use){p, va, fo, fs};
            return true;
        }
    }
    return false;
}

/* A macOS kernel starts only from a volume that Apple sealed, or from a RAM disk. This finds the branch that leads
 * to the code with the panic text. */
static void find_root_check(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    text_use u;
    if (!find_use(k, klen, "rootvp not authenticated after mounting", &u)) return;
    uint64_t p = u.p;
    while (p >= 4 && rd32(k + u.fo + p - 4) >> 26 != 0x25) p -= 4;
    uint64_t from = p > 0x100000 ? p - 0x100000 : 0, to = u.fs - p > 0x100000 ? p + 0x100000 : u.fs - 4;
    for (uint64_t q = from; q < to; q += 4) {
        uint32_t w = rd32(k + u.fo + q);
        if ((w & 0x7e000000) != 0x34000000 && (w & 0xff000010) != 0x54000000) continue;
        if (q + (uint64_t)((int64_t)((uint64_t)(w >> 5 & 0x7ffff) << 45) >> 43) == p) out->root_check_va = u.va + q - lo + out->kc_va;
    }
}

/* Lab: the conditional branches that lead to the code using WORDS, from the kernel's lowest address on. */
int lab_branches(const uint8_t *k, size_t klen, const char *words, uint64_t *at, int most) {
    text_use u;
    uint64_t lo = ~0ull, off = 32;
    int found = 0;
    for (uint32_t i = 0, n = rd32(k + 16); i < n; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == LC_SEGMENT_64 && rd64(k + off + 24) < lo && rd64(k + off + 32)) lo = rd64(k + off + 24);
    if (!find_use(k, klen, words, &u)) return -1;
    uint64_t from = u.p > 0x100000 ? u.p - 0x100000 : 0, to = u.fs - u.p > 0x100000 ? u.p + 0x100000 : u.fs - 4, first = u.p;
    for (int i = 0; i < 60 && first >= 4; i++) {
        uint32_t w = rd32(k + u.fo + first - 4);
        if (w >> 26 == 0x05 || w == 0xd65f0fff || w == 0xd65f03c0 || w >> 26 == 0x25) break;
        first -= 4;
    }
    for (uint64_t q = from; q < to && found < most; q += 4) {
        uint32_t w = rd32(k + u.fo + q);
        uint64_t goes;
        if ((w & 0x7e000000) == 0x34000000 || (w & 0xff000010) == 0x54000000) goes = q + (uint64_t)((int64_t)((uint64_t)(w >> 5 & 0x7ffff) << 45) >> 43);
        else if ((w & 0x7e000000) == 0x36000000) goes = q + (uint64_t)((int64_t)((uint64_t)(w >> 5 & 0x3fff) << 50) >> 48);
        else continue;
        if (goes >= first && goes <= u.p && (q < first || q > u.p)) at[found++] = u.va + q - lo;
    }
    return found;
}

/* Lab: the last conditional branch before the code using WORDS that goes past it, and the same as one without a condition. */
uint64_t lab_jump(const uint8_t *k, size_t klen, const char *words, uint32_t *always) {
    text_use u;
    uint64_t lo = ~0ull, off = 32;
    for (uint32_t i = 0, n = rd32(k + 16); i < n; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == LC_SEGMENT_64 && rd64(k + off + 24) < lo && rd64(k + off + 32)) lo = rd64(k + off + 24);
    if (!find_use(k, klen, words, &u)) return 0;
    for (uint64_t q = u.p - 4; q > u.p - 160; q -= 4) {
        uint32_t w = rd32(k + u.fo + q);
        if ((w & 0x7e000000) != 0x34000000 && (w & 0xff000010) != 0x54000000) continue;
        int64_t by = (int64_t)((uint64_t)(w >> 5 & 0x7ffff) << 45) >> 45;
        if (by <= 0 || q + 4 * (uint64_t)by <= u.p) continue;
        *always = 0x14000000 | (uint32_t)by;
        return u.va + q - lo;
    }
    return 0;
}

/* At the end of a shutdown the kernel prints "CPU halted", asks its platform driver to switch off, which here has no way to do so, and
 * loops. This finds the instruction after that printf. */
static void find_halt(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    text_use u;
    if (!find_use(k, klen, "CPU halted\n", &u)) return;
    for (uint64_t q = u.p + 8; q < u.p + 24 && q + 8 <= u.fs; q += 4)
        if (rd32(k + u.fo + q) >> 26 == 0x25) {
            out->halt_va = u.va + q + 4 - lo + out->kc_va;
            return;
        }
}

/* Whether a function keeps its argument N, "mov xM, xN" or a store, or writes to where it points. */
static bool keeps_argument(const uint8_t *code, unsigned n) {
    for (int i = 0; i < 160; i++) {
        uint32_t w = rd32(code + 4 * i);
        if ((w & 0xffffffe0) == (0xaa0003e0 | n << 16)) return true;
        if (((w & 0x3fc00000) == 0x39000000 || (w & 0x3fe00000) == 0x38000000) && (w & 31) == n) return true;
        if ((w & 0xffffffe0) == (0xf9000000 | n << 5) || (w & 0xffffffe0) == (0xb9000000 | n << 5)) return true;
        if ((w & 0x7fc00000) == 0x29000000 && ((w & 31) == n || (w >> 10 & 31) == n)) return true;
    }
    return false;
}

static uint64_t function_at(const uint8_t *code, uint64_t p) {
    uint64_t q = p;
    while (q >= 4 && p - q < 0x1000 && rd32(code + q) != 0xd503237f) q -= 4;
    return rd32(code + q) == 0xd503237f ? q : 0;
}

/* cs_validate_hash(blobs, pager, offset, data, *bytes_processed, *tainted). Its panic texts say which one it is, and the compiler may have put them into a function of their own. */
static void find_page_check(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    text_use u;
    if (!find_use(k, klen, "offset not aligned to cshash boundary", &u)) return;
    const uint8_t *code = k + u.fo;
    uint64_t at = function_at(code, u.p), apart = at;
    if (!at) return;
    if (!keeps_argument(code + at, 5))
        for (uint64_t p = at = 0; p + 4 <= u.fs && !at; p += 4) {
            uint32_t w = rd32(code + p);
            if (w >> 26 == 0x25 && p + (uint64_t)((int64_t)((uint64_t)w << 38) >> 36) == apart) at = function_at(code, p);
        }
    if (at && keeps_argument(code + at, 4) && keeps_argument(code + at, 5)) out->page_check_va = u.va + at - lo + out->kc_va;
}

bool pages_unchecked(uint8_t *ram, const boot_layout *l) {
    static const uint32_t code[] = {0x52880008 /* mov w8, #0x4000 */, 0xf9000088 /* str x8, [x4]: a whole page is done */, 0xb90000bf /* str wzr, [x5]: nothing wrong with it */,
                                    0x52800020 /* mov w0, #1: it was checked */, 0xd65f03c0 /* ret */};
    if (l->page_check_va) memcpy(ram + (l->page_check_va - l->virt_base), code, sizeof code);
    return l->page_check_va;
}

/* For Rosetta. After a comparison of floating-point numbers an Intel program finds in the flag PF whether they could be compared at all: with NaN they can't. Rosetta reads PF from bit 26 of NZCV,
 * which Apple's processors fill in a mode that Hypervisor.framework doesn't give a VM (bit 4 of ACTLR_EL1). In our VM PF is always 0, and NaN equals every number. Rosetta's comparisons end with
 * "axflag", and after it "can't be compared" is Z and not C, so two instructions of the same length find it out: cset wD, eq; csel wD, wD, wzr, lo. Apple's Intel libraries come translated, as
 * signed files, and each of their pages passes the check that pages_unchecked has emptied. So the change is made there, in memory, page by page. The files stay as they are. A place whose
 * instructions lie on two pages is missed, about one in 1,000, and PF after whole numbers stays 0 there. What Rosetta translates itself is made right in its translators, guest/rosetta.c. */
#include "compared.h"
bool numbers_compared(uint8_t *ram, const boot_layout *l) {
    uint8_t *at = ram + (l->page_check_va - l->virt_base);
    if (!l->page_check_va) return false;
    for (size_t i = 5; i < sizeof page_code / 4; i++) if (rd32(at + 4 * i) == 0xd503237f) return false;
    memcpy(at, page_code, sizeof page_code);
    return true;
}

/* On the way to a program without pointer authentication, as the shell of macOS 12 is, a kernel up to macOS 13.3.1 changes SCTLR_EL1 and compares it with the value that it expects, in an
 * endless loop if it's another one. The value has DSSBS, bit 44, which processors without FEAT_SSBS, as the M5, always read as 0. This finds where the bit gets into such a value:
 * "movk xN, #0x1000, lsl #32" before "cmp xM, xN" and "b.ne .", where xM was read from the register. At its start the kernel builds both sides itself, and there the bit stays. */
static void find_ssbs(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    uint64_t off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || !(rd32(k + off + 60) & 4) || fo > klen || fs > klen - fo) continue;
        for (uint64_t p = 64; p + 4 <= fs; p += 4) {
            const uint8_t *at = k + fo + p;
            uint32_t cmp = rd32(at - 4);
            if (rd32(at) != 0x54000001 || (cmp & 0xffe0fc1f) != 0xeb00001f) continue;
            bool read = false;
            for (int b = 8; b <= 64; b += 4) read = read || rd32(at - b) == (0xd5381000 | (cmp >> 5 & 31));
            if (!read) continue;
            for (int b = 8; b <= 24; b += 4) {
                uint32_t w = rd32(at - b);
                if (w != (0xf2c20000 | (cmp >> 16 & 31))) continue;
                if (out->nssbs < MAX_SSBS) out->ssbs_va[out->nssbs++] = va + p - (uint64_t)b - lo + out->kc_va;
                break;
            }
        }
    }
}

int without_ssbs(uint8_t *ram, const boot_layout *l) {
    for (int i = 0; i < l->nssbs; i++) {
        uint8_t *at = ram + (l->ssbs_va[i] - l->virt_base);
        uint32_t w = rd32(at) & ~(0xffffu << 5);
        memcpy(at, &w, 4);
    }
    return l->nssbs;
}

/* For an Intel program, on the way there and back, the kernel sets and reads two registers of Apple's own: S3_6_C15_C8_3, the processor's PF and AF, and S3_6_C15_C2_5, how it calculates with
 * floating point. Hypervisor.framework has them only for Apple's own programs, so in our VM each is an undefined instruction, and the kernel's end at the first Intel program. This finds them. */
static void find_own_registers(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    uint64_t off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || !(rd32(k + off + 60) & 4) || fo > klen || fs > klen - fo) continue;
        for (uint64_t p = 0; p + 4 <= fs; p += 4) {
            uint32_t w = rd32(k + fo + p) & ~(1u << 21 | 31);
            if ((w == 0xd51ef860 || w == 0xd51ef2a0) && out->nown < MAX_OWN) out->own_va[out->nown++] = va + p - lo + out->kc_va;
        }
    }
}

int without_own_registers(uint8_t *ram, const boot_layout *l) {
    for (int i = 0; i < l->nown; i++) {
        uint8_t *at = ram + (l->own_va[i] - l->virt_base);
        uint32_t w = rd32(at);
        if ((w & ~(1u << 21 | 31)) != 0xd51ef860 && (w & ~(1u << 21 | 31)) != 0xd51ef2a0) continue;
        w = w & 1u << 21 ? 0xd2800000 | (w & 31) /* mov xN, #0 */ : 0xd503201f;
        memcpy(at, &w, 4);
    }
    return l->nown;
}

/* The kernel switches the memory's order at every way into it from an Intel program and back, by ACTLR_EL1, which the hypervisor answers itself, about 0.8 us each time and four times for a
 * system call. Here the order stays as it is in the kernel and changes only when a processor goes back to a program of the other kind. KEPT is a register that the kernel doesn't use and
 * that holds what this processor is set to. False if the code doesn't look as expected; then each way switches as Apple has it. */
bool order_kept(uint8_t *ram, const boot_layout *l, uint32_t kept) {
    enum { GET = 0xd5381000, SET = 0xd5181000, NOP = 0xd503201f, ISB = 0xd5033fdf };
    uint8_t *in[MAX_OWN], *out = NULL;
    int n = 0;
    for (int i = 0; i < l->nown; i++) {
        uint8_t *at = ram + (l->own_va[i] - l->virt_base);
        if (rd32(at) == 0xd53ef860 && n < MAX_OWN) in[n++] = at;
        if (rd32(at) == 0xd51ef860) { if (out) return false; out = at; }
    }
    if (!out || !n) return false;
    uint8_t *test = NULL;
    for (int b = 4; b <= 64 && !test; b += 4) if ((rd32(out - b) & 0xfff8001f) == 0x36000000) test = out - b;
    if (!test || (rd32(test - 4) & 0xffc003ff) != 0xf9400060) return false; /* ldr x0, [x3, #..]; tbz x0, #0, on */
    uint32_t on = rd32(test) >> 5 & 0x3fff, end = 0;
    for (uint32_t i = 1; i < on && i < 24 && !end; i++) if ((rd32(test + 4 * i) & 0xfc000000) == 0x14000000 && (rd32(test + 4 * i) & 0x3ffffff) + i == on && test + 4 * i > out) end = i;
    bool free_x1 = false;
    for (uint32_t i = 0; i < 4; i++) free_x1 = free_x1 || (rd32(test + 4 * (on + i)) & 0xfff0001f) == 0xd5300001;
    const uint32_t code[] = {0xd5200001 | kept << 5 /* mrs x1, KEPT */, 0x4a000021 /* eor w1, w1, w0 */, 0x36000001 | (on - 2) << 5 /* tbz w1, #0, on */, 0x92400000 /* and x0, x0, #1 */,
                             0xd5000000 | kept << 5 /* msr KEPT, x0 */, GET | 0x21, 0xb37f0001 /* bfi x1, x0, #1, #1 */, SET | 0x21, ISB, 0x14000000 | (on - 9) /* b on */};
    if (end < sizeof code / 4 || !free_x1) return false;
    for (int i = 0; i < n; i++) {
        int get = 0, set = 0;
        for (int w = 1; w < 16; w++) get = get ?: rd32(in[i] + 4 * w) == (GET | 0x20) ? w : 0, set = set ?: rd32(in[i] + 4 * w) == (SET | 0x20) ? w : 0;
        if (!get || set < get) return false;
        for (int d = -1; d < 2; d += 2) if ((rd32(in[i] + 4 * (set + d)) & 0xfffff0ff) != 0xd503309f && rd32(in[i] + 4 * (set + d)) != ISB) return false; /* dsb or isb */
    }
    const uint32_t nop = NOP, none = 0xd2800000;
    for (int i = 0; i < n; i++)
        for (int w = 1; w < 16; w++) {
            uint32_t was = rd32(in[i] + 4 * w);
            if (was == (GET | 0x20)) memcpy(in[i] + 4 * w, &none, 4);
            if (was != (SET | 0x20)) continue;
            for (int d = -1; d < 2; d++) memcpy(in[i] + 4 * (w + d), &nop, 4);
            break;
        }
    for (uint32_t i = 0; i <= end; i++) memcpy(test + 4 * i, i < sizeof code / 4 ? &code[i] : &nop, 4);
    return true;
}

/* The kernel's setting kern.osreleasetype. launchd writes "Restore" into it, from the disk's SystemVersion.plist, and Sandbox of macOS 12 to 15 reads it: until it says so, and without a
 * protected disk, as with a RAM disk, Sandbox refuses all that isn't on APFS, /dev too. Apple's loader in process 1 then tries 1.65 s long to open /dev/null, before launchd can say a word.
 * The setting's description names it: 40 bytes before the pointer to that text stands the pointer to the setting, then its size. */
static void find_release_type(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    static const char words[] = "The ReleaseType from SystemVersion.plist";
    const uint8_t *text = memmem(k, klen, words, sizeof words);
    uint64_t at = text ? (uint64_t)(text - k) : 0, target = 0, off = 32;
    for (uint32_t pass = 0; at && pass < 2; pass++, off = 32)
        for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
            uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
            if (rd32(k + off) != LC_SEGMENT_64 || fo > klen || fs > klen - fo) continue;
            if (!pass && at - fo < fs) target = va + at - fo - lo;
            for (uint64_t p = 40; pass && target && !(rd32(k + off + 60) & 4) && p + 8 <= fs; p += 8) {
                uint64_t to = rd64(k + fo + p - 40) & 0x3fffffff;
                if ((rd64(k + fo + p) & 0x3fffffff) != target || rd32(k + fo + p - 32) != RELEASE_TYPE_SIZE || to + RELEASE_TYPE_SIZE > out->kc_size) continue;
                out->release_type_va = out->kc_va + to;
                return;
            }
        }
}

bool is_restore_system(uint8_t *ram, const boot_layout *l) {
    char *at = l->release_type_va ? (char *)(ram + (l->release_type_va - l->virt_base)) : NULL;
    if (!at || *at) return false;
    memcpy(at, "Restore", 8);
    return true;
}

static int darwin_of(const uint8_t *k, size_t klen) {
    static const char words[] = "Darwin Kernel Version ";
    const char *at = memmem(k, klen, words, sizeof words - 1);
    if (!at || (size_t)(at - (const char *)k) + sizeof words + 8 >= klen) return 0;
    char *end;
    long major = strtol(at + sizeof words - 1, &end, 10), minor = *end == '.' ? strtol(end + 1, NULL, 10) : 0;
    return (int)(major * 100 + minor);
}

/* Opening a screen without a graphics card switches the kernel's console over and back, and that number lies in memory which this kernel has made read-only by then, so the kernel stops. Apple's own machines never
 * get there, since their screens have another driver. This finds the two instructions that write the number. */
static void find_console_switch(const uint8_t *k, size_t klen, uint64_t lo, boot_layout *out) {
    text_use u;
    if (!find_use(k, klen, "kPEDisableScreen %d", &u)) return;
    const uint8_t *code = k + u.fo;
    uint64_t at = function_at(code, u.p), page[32] = {0}, first = 0, last = 0, off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == LC_SEGMENT_64 && !strncmp((const char *)k + off + 8, "__DATA_CONST", 16)) first = rd64(k + off + 24), last = first + rd64(k + off + 32);
    uint64_t found[2] = {0}, word = 0;
    int n = 0;
    for (uint64_t p = at + 4; at && p + 4 <= u.fs && p < at + 0x1000 && rd32(code + p) != 0xd503237f; p += 4) {
        uint32_t w = rd32(code + p), to = w & 31, from = w >> 5 & 31;
        if ((w & 0x9f000000) == 0x90000000) {
            page[to] = ((u.va + p) & ~0xfffull) + (uint64_t)((int64_t)((uint64_t)((w >> 5 & 0x7ffff) << 2 | (w >> 29 & 3)) << 43) >> 31);
        } else if ((w & 0xffc00000) == 0x91000000 && page[from]) {
            page[to] = page[from] + (w >> 10 & 0xfff);
        } else if ((w & 0xffc00000) == 0xb9000000 && page[from]) {
            uint64_t where = page[from] + (w >> 10 & 0xfff) * 4;
            if (where < first || where >= last) continue;
            if (n == 2 || (n && where != word)) return;
            word = where, found[n++] = u.va + p - lo + out->kc_va;
        }
    }
    if (n == 2) out->console_va[0] = found[0], out->console_va[1] = found[1];
}

bool screen_can_open(uint8_t *ram, const boot_layout *l) {
    const uint32_t nothing = 0xd503201f;
    for (int i = 0; i < 2 && l->console_va[1]; i++) memcpy(ram + (l->console_va[i] - l->virt_base), &nothing, 4);
    return l->console_va[1];
}

static int place_kernel(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out) {
    const uint8_t *k = in->kernel.data;
    size_t klen = in->kernel.len;
    if (klen < 32 || rd32(k) != 0xfeedfacf || rd32(k + 12) != MH_FILESET) FAIL("the kernel isn't a kernel collection");
    uint32_t ncmds = rd32(k + 16);
    uint64_t lo = ~0ull, hi = 0, entry = 0, off = 32;
    for (uint32_t i = 0; i < ncmds; i++, off += rd32(k + off + 4)) {
        if (off + 8 > klen || rd32(k + off + 4) < 8 || off + rd32(k + off + 4) > klen) FAIL("damaged kernel header");
        uint32_t c = rd32(k + off);
        if (c == LC_SEGMENT_64 && rd64(k + off + 32)) {
            uint64_t va = rd64(k + off + 24), vs = rd64(k + off + 32);
            if (va < lo) lo = va;
            if (va + vs > hi) hi = va + vs;
        } else if (c == LC_UNIXTHREAD) {
            entry = rd64(k + off + 16 + 32 * 8);
        } else if (c == LC_UUID) {
            const uint8_t *u = k + off + 8;
            snprintf(out->kernel_uuid, sizeof out->kernel_uuid,
                     "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X", u[0], u[1], u[2], u[3], u[4], u[5],
                     u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15]);
        }
    }
    if (!entry || lo >= hi) FAIL("no entry point in the kernel");

    uint64_t slide = (uint64_t)in->slide_blocks * L2;
    uint64_t kc_off = lo % L2;
    while (kc_off < ALIGN(in->trustcache.len + 8, PAGE) + 2 * PAGE + 0x200000) kc_off += L2;
    out->kc_pa = m->ram_base + kc_off;
    out->kc_va = lo + slide;
    out->virt_base = out->kc_va - kc_off;
    out->kc_size = ALIGN(hi - lo, PAGE);
    out->entry_pa = entry - lo + out->kc_pa;
    if (kc_off + out->kc_size > m->ram_size) FAIL("the kernel doesn't fit in memory");

    off = 32;
    for (uint32_t i = 0; i < ncmds; i++, off += rd32(k + off + 4)) {
        uint32_t c = rd32(k + off);
        if (c == LC_SEGMENT_64) {
            uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
            if (!fs) continue;
            if (fo > klen || fs > klen - fo || va - lo + fs > out->kc_size) FAIL("damaged kernel segment");
            if (!in->sites) memcpy(ram + kc_off + (va - lo), k + fo, fs);
        } else if (c == LC_FILESET_ENTRY && out->nkexts < MAX_KEXTS) {
            uint32_t s = rd32(k + off + 24);
            snprintf(out->kexts[out->nkexts].name, sizeof out->kexts[0].name, "%s", (const char *)k + off + s);
            if (!strcmp(out->kexts[out->nkexts].name, "com.apple.security.Image4") && !in->sites) find_nonce_sleep(k, klen, rd64(k + off + 16), lo, out);
            if (!strcmp(out->kexts[out->nkexts].name, "com.apple.kernel") && !in->sites) find_variant(k, klen, rd64(k + off + 16), lo, out);
            if (!strcmp(out->kexts[out->nkexts].name, "com.apple.iokit.IOTimeSyncFamily") && !in->sites) find_clock(k, klen, rd64(k + off + 16), lo, out);
            if (!in->sites) find_storage(k, klen, rd64(k + off + 16), out->kexts[out->nkexts].name, lo, out);
            entry_range(k, klen, rd64(k + off + 16), slide, &out->kexts[out->nkexts].lo, &out->kexts[out->nkexts].hi);
            if (out->kexts[out->nkexts].hi) out->nkexts++;
        }
    }

    for (int i = 0; i < in->nsites && in->sites; i++) out->site_va[out->nsites++] = out->kc_va + in->sites[i];
    if (in->sites) {
        out->darwin = in->darwin;
        out->old_nvram = out->darwin && out->darwin <= 2104;
        out->sleep_ms = in->sleep_ms;
        out->sleep_va = in->sleep_at ? out->kc_va + in->sleep_at : 0;
        out->root_check_va = in->root_check_at ? out->kc_va + in->root_check_at : 0;
        out->clock_va = in->clock_at ? out->kc_va + in->clock_at : 0;
        out->counted_va = in->counted_at ? out->kc_va + in->counted_at : 0;
        out->halt_va = in->halt_at ? out->kc_va + in->halt_at : 0;
        out->variant_va = in->variant_at ? out->kc_va + in->variant_at : 0;
        out->page_check_va = in->page_check_at ? out->kc_va + in->page_check_at : 0;
        out->release_type_va = in->release_type_at ? out->kc_va + in->release_type_at : 0;
        for (int i = 0; i < 2; i++) out->console_va[i] = in->console_at[i] ? out->kc_va + in->console_at[i] : 0;
        for (int i = 0; i < 3; i++) out->storage_va[i] = in->storage_at[i] ? out->kc_va + in->storage_at[i] : 0;
        return 0;
    }
    out->darwin = darwin_of(k, klen);
    out->old_nvram = out->darwin && out->darwin <= 2104;
    find_counted_twice(k, klen, lo, out);
    find_root_check(k, klen, lo, out);
    find_halt(k, klen, lo, out);
    find_page_check(k, klen, lo, out);
    if (out->darwin && out->darwin < 2100) find_console_switch(k, klen, lo, out);
    if (out->darwin && out->darwin < 2500) find_release_type(k, klen, lo, out);
    if (out->darwin && out->darwin < 2300) find_ssbs(k, klen, lo, out);
    find_own_registers(k, klen, lo, out);
    const uint8_t *mem = ram + kc_off;
    for (uint64_t o = 0; o + 8 <= out->kc_size; o += 4) {
        if (rd32(mem + o) != 0xd4000002) continue;
        if (rd32(mem + o + 4) != 0xb5000000 && (o < 32 || key_call_at(mem + o) < 3 || key_call_at(mem + o) > 5)) continue;
        if (out->nsites == MAX_SITES) FAIL("more pointer-authentication call sites than expected");
        out->site_va[out->nsites++] = out->kc_va + o;
    }
    return 0;
}

static void absent(dt_node *n, const char *name) {
    uint64_t r[2] = {~0ull, ~0ull};
    if (dt_get(n, name)) dt_set(n, name, r, sizeof r);
}

#define NVRAM_BANK 0x10000u
#define VRAM (128ull << 20)

static void nvram_part(uint8_t *at, uint8_t kind, const char *name, uint32_t len) {
    uint32_t sum = kind;
    at[0] = kind;
    at[2] = (uint8_t)(len >> 4), at[3] = (uint8_t)(len >> 12);
    strncpy((char *)at + 4, name, 12);
    for (int i = 2; i < 16; i++) sum += at[i];
    while (sum > 0xff) sum = (sum & 0xff) + (sum >> 8);
    at[1] = (uint8_t)sum;
}

/* The store as CHRP had it, parts with a name each and a checksum over all: what macOS 12.0 to 12.2 read. They panic when the sum is wrong.
 * 12.3 and 12.3.1 read the new form too, but panic there as soon as a program sets a variable (IONVRAMV3Handler::setVariable reads an entry before it has one). */
static void old_nvram(uint8_t *b) {
    memset(b, 0, NVRAM_BANK);
    nvram_part(b, 0x5a, "2nvram", 0x20);
    b[20] = 1;
    nvram_part(b + 0x20, 0x70, "2common", 0x8000);
    nvram_part(b + 0x8020, 0x70, "2system", 0x4000);
    nvram_part(b + 0xc020, 0x7f, "wwwwwwwwwwww", NVRAM_BANK - 0xc020);
    uint32_t low = 1, high = 0;
    for (size_t i = 20; i < NVRAM_BANK; i++) low = (low + b[i]) % 65521, high = (high + low) % 65521;
    low |= high << 16;
    memcpy(b + 16, &low, 4);
}

/* An empty store in the V3 format, for macOS 12.4 and newer; the kernel panics without one. */
static void set_nvram(dt_node *chosen, bool old) {
    uint8_t *b = malloc(NVRAM_BANK);
    memset(b, 0xff, NVRAM_BANK);
    uint32_t head[6] = {0x4e565633, NVRAM_BANK, 1, 0x00015afe, 0x4000, 0xc000};
    memcpy(b, head, sizeof head);
    if (old) old_nvram(b);
    dt_set(chosen, "nvram-proxy-data", b, NVRAM_BANK);
    dt_set32(chosen, "nvram-bank-size", NVRAM_BANK);
    dt_set32(chosen, "nvram-bank-count", 2);
    dt_set32(chosen, "nvram-current-bank", 0);
    dt_set32(chosen, "nvram-total-size", 2 * NVRAM_BANK);
    dt_set32(chosen, "nvram-raw", 0);
    free(b);
}

static void set_values(dt_node *root, const char *list) {
    char item[256], *end;
    while (list && *(list += strspn(list, " "))) {
        size_t n = strcspn(list, " ");
        snprintf(item, sizeof item, "%.*s", (int)n, list);
        list += n;
        char *value = strchr(item, '='), *name;
        if (!value) continue;
        *value = 0;
        if (!(name = strrchr(item, '/'))) continue;
        *name = 0;
        dt_set32(dt_ensure(root, item), name + 1, (uint32_t)strtoul(value + 1, &end, 0));
    }
}

static void dt_set_root(dt_node *root, const char *volume) {
    dt_node *chosen = dt_ensure(root, "chosen");
    char matching[256];
    snprintf(matching, sizeof matching, "<dict><key>IOProviderClass</key><string>IOMedia</string><key>UUID</key><string>%s</string></dict>", volume);
    dt_setstr(chosen, "root-matching", matching);
    /* Lab: a whole system, UVM_FULL="PREBOOT GROUP SYSTEM", the UUIDs of its volumes. */
    char preboot[40], group[40], system[40];
    if (getenv("UVM_FULL") && sscanf(getenv("UVM_FULL"), "%39s %39s %39s", preboot, group, system) == 3) {
        dt_remove(chosen, "osenvironment"), dt_remove(chosen, "boot-type"), dt_remove(chosen, "boot-command");
        if (!getenv("UVM_MATCH")) dt_remove(chosen, "root-matching");
        dt_setstr(chosen, "boot-uuid", getenv("UVM_BOOT_GROUP") ? group : system);
        dt_setstr(chosen, "apfs-preboot-uuid", preboot);
        dt_setstr(chosen, "associated-volume-group", group);
        snprintf(matching, sizeof matching, "/%s/boot", group);
        dt_setstr(chosen, "boot-objects-path", matching);
        if (getenv("UVM_SNAPSHOT")) dt_setstr(chosen, "root-snapshot-name", getenv("UVM_SNAPSHOT"));
        if (getenv("UVM_LIVE")) dt_set32(chosen, "root-live-fs", 1);
        /* Lab: UVM_BLOB, the system volume's hash with its ticket (IMG4) behind the 48 bytes of that ticket's own hash, as iBoot hands it over. */
        FILE *f = getenv("UVM_BLOB") ? fopen(getenv("UVM_BLOB"), "rb") : NULL;
        if (f) {
            static uint8_t blob[65536];
            size_t n = fread(blob, 1, sizeof blob, f);
            fclose(f);
            if (n > 48) dt_set(chosen, "boot-manifest-hash", blob, 48), dt_set(dt_ensure(root, "chosen/secure-boot-hashes"), "system-volume-auth-blob", blob + 48, (uint32_t)(n - 48));
        }
        /* Lab: UVM_SPIH, 48 bytes: the hash of the cryptexes' ticket, which the Mac's own policy holds and iBoot hands over. macOS 13 compares it with the ticket. */
        f = getenv("UVM_SPIH") ? fopen(getenv("UVM_SPIH"), "rb") : NULL;
        if (f) {
            uint8_t spih[48];
            if (fread(spih, 1, 48, f) == 48) dt_set(dt_ensure(root, "chosen/asmb"), "lp-spih", spih, 48);
            fclose(f);
        }
    }
}

static int fill_tree(const machine *m, const boot_inputs *in, dt_node *root, boot_layout *l, uint64_t panic_pa) {
    dt_resolve_placeholders(root);
    /* They promise a small storage for the key store. Without that device the key store's driver waits for it, and so does each program in a sandbox. */
    if (!in->key_storage) dt_remove_everywhere(root, "has-xart"), dt_remove_everywhere(root, "ean-storage-present");
    dt_node *chosen = dt_ensure(root, "chosen");
    dt_set64(chosen, "dram-base", m->ram_base);
    dt_set64(chosen, "dram-size", m->ram_size);
    dt_set(chosen, "random-seed", in->seed, sizeof in->seed);
    dt_set32(chosen, "embedded-panic-log-size", 0x1fc000);
    static const char *ones[] = {"secure-boot", "effective-security-mode-ap", "effective-production-status-ap", "security-domain",
        "sepfw-never-boot", "mix-n-match-prevention-status", "gid-aes-key", "uid-aes-key", "system-trusted", "production-cert",
        "certificate-security-mode", "certificate-production-status", "chip-epoch", "allow-ecid-mismatch", "security-downgradable"};
    static const char *zeros[] = {"sepfw-load-at-boot", "kernel-ctrr-to-be-enabled", "override-platform-only-code",
        "internal-use-only-unit", "engineering-use-only-unit", "factory-prerelease-global-trust", "external-boot", "avp-features",
        "enable-avp-fairplay", "guest_amx_version"};
    for (size_t i = 0; i < sizeof ones / sizeof *ones; i++) dt_set32(chosen, ones[i], 1);
    for (size_t i = 0; i < sizeof zeros / sizeof *zeros; i++) dt_set32(chosen, zeros[i], 0);
    dt_set32(chosen, "chip-id", 0xfe00);
    dt_set32(chosen, "board-id", 0x20);
    dt_set32(chosen, "boot-command", 7);
    dt_setstr(chosen, "boot-nonce-hash-method", "sha2-384");
    dt_set(chosen, "boot-nonce", in->seed, 8);
    dt_set(chosen, "boot-manifest-hash", in->seed + 8, 48);
    dt_set(chosen, "cl4-entropy", in->seed + 56, 192);
    dt_setstr(chosen, "firmware-version", "uvm-boot-test");
    dt_setstr(chosen, "system-firmware-version", "uvm-boot-test");
    dt_setstr(chosen, "boot-type", "remote");
    dt_setstr(chosen, "osenvironment", "upgrade");
    dt_set64(chosen, "unique-chip-id", in->machine_id ? in->machine_id : 0x7576u);

    set_nvram(chosen, l->old_nvram);

    dt_node *manifest = dt_ensure(root, "chosen/manifest-properties");
    dt_set64(manifest, "ECID", in->machine_id ? in->machine_id : 0x7576u);
    dt_set(manifest, "BNCH", in->seed + 8, 48);

    dt_node *asmb = dt_ensure(root, "chosen/asmb");
    dt_set64(asmb, "lp-sip0", in->sip_flags);
    dt_set32(asmb, "lp-sip1", (in->sip_flags & 0x800) != 0);

    dt_node *map = dt_ensure(root, "chosen/memory-map");
    for (uint32_t i = 0; i < map->nprops; i++)
        if (map->props[i].len == 16) absent(map, map->props[i].name);
    dt_setrange(map, "TrustCache", l->tc_pa, in->trustcache.len + 8);
    dt_setrange(map, "DeviceTree", l->dt_pa, l->dt_size);
    dt_setrange(map, "BootArgs", l->bootargs_pa, PAGE);
    if (in->root_volume) {
        dt_set_root(root, in->root_volume);
    } else {
        dt_setrange(map, "RAMDisk", l->ramdisk_pa, in->ramdisk.len);
        char preboot[40], group[40], system[40], place[64];
        if (getenv("UVM_FULL") && sscanf(getenv("UVM_FULL"), "%39s %39s %39s", preboot, group, system) == 3) {
            const char *w = getenv("UVM_PART") ? getenv("UVM_PART") : "abcdefg";
            if (strchr(w, 'a')) dt_remove(chosen, "osenvironment");
            if (strchr(w, 'b')) dt_remove(chosen, "boot-type");
            if (strchr(w, 'c')) dt_remove(chosen, "boot-command");
            if (strchr(w, 'd')) dt_setstr(chosen, "boot-uuid", group);
            if (strchr(w, 'e')) dt_setstr(chosen, "apfs-preboot-uuid", preboot);
            if (strchr(w, 'f')) dt_setstr(chosen, "associated-volume-group", group);
            snprintf(place, sizeof place, "/%s/boot", group);
            if (strchr(w, 'g')) dt_setstr(chosen, "boot-objects-path", place);
        }
        FILE *f = getenv("UVM_BLOB") ? fopen(getenv("UVM_BLOB"), "rb") : NULL;
        if (f) {
            static uint8_t blob[256];
            if (fread(blob, 1, 256, f) == 256) dt_set(chosen, "boot-manifest-hash", blob, 48), dt_set(dt_ensure(root, "chosen/secure-boot-hashes"), "system-volume-auth-blob", blob + 48, 208);
            fclose(f);
        }
    }

    dt_setrange(dt_ensure(root, "pram"), "reg", panic_pa, 0x1fc000);
    if (l->vram_size) dt_setrange(dt_ensure(root, "vram"), "reg", panic_pa - l->vram_size, l->vram_size);
    /* AppKit in macOS 11 and 12 asks for the color of the Mac's case. If this doesn't say that there is only one, it waits 5 s for a part that only a real Mac has. */
    if (l->darwin / 100 == 20 || l->darwin / 100 == 21) dt_set32(dt_ensure(root, "product"), "device-colors", 0);
    dt_remove_child(root, "osenvironments");
    dt_ensure(root, "defaults");

    dt_node *cpus = dt_path(root, "cpus");
    if (!cpus || !cpus->nkids) return -1;
    for (uint32_t i = 0; i < cpus->nkids;) {
        dt_node *c = cpus->kids[i];
        if ((int)i >= m->cpus) {
            char name[64];
            snprintf(name, sizeof name, "%s", dt_name(c));
            dt_remove_child(cpus, name);
            continue;
        }
        if (dt_get(c, "timebase-frequency") && dt_get(c, "timebase-frequency")->len == 4)
            dt_set32(c, "timebase-frequency", (uint32_t)m->timebase);
        else
            dt_set64(c, "timebase-frequency", m->timebase);
        i++;
    }
    dt_set32(cpus, "max_cpus", (uint32_t)m->cpus);

    dt_node *io = dt_path(root, "arm-io");
    dt_prop *ranges = dt_get(io, "ranges");
    if (!ranges || ranges->len < 24) return -1;
    if (m->soc) memcpy(ranges->data + 8, &m->soc, 8);
    uint64_t soc = rd64(ranges->data + 8);
    dt_node *gic = dt_child(io, "gic");
    if (!gic) return -1;
    uint64_t greg[4] = {m->gicd - soc, m->gicd_size, m->gicr - soc, m->gicr_size};
    dt_set(gic, "reg", greg, sizeof greg);
    /* macOS 11's driver finds each processor's half by this list and wants a place of its own for each half. Later ones stop at such a tree. */
    if (dt_get(gic, "gicr-cpu-phys-id-list")) {
        uint32_t ids[16], n = (uint32_t)m->cpus;
        uint64_t each[2 + 2 * 16] = {greg[0], greg[1]};
        if (!n || n > 16) return -1;
        for (uint32_t c = 0; c < n; c++) ids[c] = c, each[2 + 2 * c] = greg[2] + c * (greg[3] / n), each[3 + 2 * c] = greg[3] / n;
        dt_set(gic, "gicr-cpu-phys-id-list", ids, 4 * n), dt_set(gic, "reg", each, 16 * (1 + n));
    }
    dt_node *pcie = dt_child(io, "pcie");
    dt_prop *window = pcie ? dt_get(pcie, "ranges") : NULL;
    if (m->ecam) {
        if (!window || window->len != 28) return -1;
        uint64_t frames[6] = {greg[0], greg[1], greg[2], greg[3], m->msi_frame - soc, 0x10000};
        uint64_t map[3] = {m->pci_mem, m->pci_mem - soc, m->pci_mem_size};
        dt_prop *line = dt_get(pcie, "interrupt-base");
        l->pci_lines = !dt_get(pcie, "msi-frame-index");
        if (l->pci_lines && (!line || line->len < 4)) return -1;
        if (l->pci_lines) l->pci_line_base = rd32(line->data);
        else dt_set(gic, "reg", frames, sizeof frames);
        memcpy(window->data + 4, map, sizeof map);
        dt_setrange(pcie, "reg", m->ecam - soc, m->ecam_size);
    }
    static const char *never[] = {"avp-ctrr", "gfx", "iosurface-mapper"};
    static const char *extra[] = {"avp-rtc", "pvpanic", "pl061-buttons"};
    for (size_t i = 0; i < (in->graphics ? 1 : 3); i++) dt_remove_child(io, never[i]);
    if (m->minimal_tree) {
        if (!m->ecam) dt_remove_child(io, "pcie");
        for (size_t i = 0; i < sizeof extra / sizeof *extra; i++) dt_remove_child(io, extra[i]);
        dt_node *clock = dt_child(io, "pl031-rtc") ? dt_child(io, "pl031-rtc") : dt_child(io, "rtc"); /* its name until macOS 13 */
        if (clock) dt_setrange(clock, "reg", m->rtc - soc, 0x1000);
    } else {
        dt_remove_child(io, "pl031-rtc");
    }
    dt_setrange(dt_child(io, "uart0"), "reg", m->uart - soc, 0x1000);
    dt_node *aes = dt_child(io, "aes");
    dt_prop *areg = aes ? dt_get(aes, "reg") : NULL, *airq = aes ? dt_get(aes, "interrupts") : NULL;
    if (areg && areg->len >= 32 && airq && airq->len >= 4) {
        for (int i = 0; i < 2; i++) l->aes_pa[i] = soc + rd64(areg->data + i * 16);
        l->aes_irq = rd32(airq->data);
    }
    for (int i = 0; i < 2 && in->graphics; i++) {
        dt_node *n = dt_child(io, never[1 + i]);
        dt_prop *reg = n ? dt_get(n, "reg") : NULL, *irq = n ? dt_get(n, "interrupts") : NULL;
        if (!reg || reg->len < 16 || !irq || irq->len < 4) return -1;
        l->graphics[i].pa = soc + rd64(reg->data);
        l->graphics[i].len = rd64(reg->data + 8);
        l->graphics[i].irq = rd32(irq->data);
    }
    if (in->graphics && in->fine && l->darwin / 100 == 20) dt_set32(dt_child(io, "gfx"), "dot-pitch", FINE_SCREEN);
    /* Without this device the driver of the system's clock looks for it for two seconds and then does what it does at once with it: it counts by the processor's clock. */
    if (in->clock_now && !dt_child(io, "timesync")) dt_set32(dt_ensure(root, "arm-io/timesync"), "local-clock", 0);
    if (!dt_path(root, "options")) return -1;
    set_values(root, in->tree_values);
    return 0;
}

int key_call_at(const uint8_t *call) {
    int low = -1, high = 0;
    for (int i = 1; i <= 8 && (low < 0 || !high); i++) {
        uint32_t w = rd32(call - 4 * i), value = w >> 5 & 0xffff;
        if ((w & 0x1f800000) != 0x12800000 || w & 0x1f) continue; /* anything but "movz x0" and "movk x0" */
        if ((w >> 21 & 3) == 0 && low < 0) low = (int)value;
        if ((w >> 21 & 3) == 1 && !high) high = (int)value;
    }
    return high == 0xc100 && low <= 6 ? low : -1;
}

int key_calls_change(uint8_t *ram, const boot_layout *l, bool shared, bool all) {
    const uint32_t nop = 0xd503201f, answered = 0xd4000022, done = 0xaa1f03e0 /* mov x0, xzr */;
    int left_out = 0;
    for (int i = 0; i < l->nsites; i++) {
        uint8_t *site = ram + (l->site_va[i] - l->virt_base);
        bool stops = rd32(site + 4) == 0xb5000000;
        int call = key_call_at(site);
        /* 3 sets a process's B keys, which only our monitor can do; 4 and 5 choose a program's own A keys, which the public framework hasn't got. The kernel makes
         * call 5 twice for every signed pointer of the library cache. */
        bool out = !all && (call == 4 || call == 5 || (call == 3 && (shared || !stops)));
        if (out) memcpy(site, &done, 4), left_out++;
        else if (stops && !shared) memcpy(site, &answered, 4);
        if (stops && shared) memcpy(site + 4, &nop, 4);
    }
    return left_out;
}

int boot_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out) {
    memset(out, 0, sizeof *out);
    if (place_kernel(m, in, ram, out)) return -1;
#define AT(pa) (ram + ((pa)-m->ram_base))

    out->tc_pa = out->kc_pa - ALIGN(in->trustcache.len + 8, PAGE);
    out->load_start = out->tc_pa - PAGE;
    uint32_t tc_head[2] = {1, 8};
    memcpy(AT(out->tc_pa), tc_head, 8);
    memcpy(AT(out->tc_pa) + 8, in->trustcache.data, in->trustcache.len);

    dt_node *root = dt_parse(in->devicetree.data, in->devicetree.len);
    if (!root) FAIL("the device tree can't be read");
    const uint64_t panic_pa = m->ram_base + m->ram_size - 0x1000000;
    /* The window server of macOS 12 to 26 takes its pictures' memory from "PurpleGfxMem", which IOSurface makes of the tree's entry for the display's memory, and waits for ever without it. */
    out->vram_size = in->graphics ? VRAM : 0;
    const uint64_t usable = panic_pa - out->vram_size - m->ram_base;
    out->dt_pa = out->kc_pa + out->kc_size;
    if (fill_tree(m, in, root, out, panic_pa)) {
        dt_free(root);
        FAIL("the device tree lacks a node that the kernel needs");
    }
    out->dt_size = dt_size(root);
    out->bootargs_pa = out->dt_pa + ALIGN(out->dt_size, PAGE);
    out->ramdisk_pa = out->bootargs_pa + PAGE;
    out->top_pa = out->ramdisk_pa + ALIGN(in->ramdisk.len, PAGE);
    if (out->top_pa + 0x10000000 > m->ram_base + usable) {
        dt_free(root);
        FAIL("the guest has too little memory");
    }
    fill_tree(m, in, root, out, panic_pa);
    dt_write(root, AT(out->dt_pa));
    dt_free(root);
    if (!in->ramdisk_elsewhere) memcpy(AT(out->ramdisk_pa), in->ramdisk.data, in->ramdisk.len);

    uint8_t *ba = AT(out->bootargs_pa);
    memset(ba, 0, PAGE);
    uint16_t rev[2] = {3, 2};
    uint64_t dt_va = out->dt_pa - m->ram_base + out->virt_base;
    uint32_t dt_len = (uint32_t)out->dt_size;
    memcpy(ba, rev, 4);
    memcpy(ba + 8, &out->virt_base, 8);
    memcpy(ba + 16, &m->ram_base, 8);
    memcpy(ba + 24, &usable, 8);
    memcpy(ba + 32, &out->top_pa, 8);
    memcpy(ba + 96, &dt_va, 8);
    memcpy(ba + 104, &dt_len, 4);
    /* The room for the command line grew with macOS 14, and the memory's whole size comes after it (boot_args in XNU's pexpert/arm64/boot.h). */
    const int room = out->darwin && out->darwin < 2300 ? 608 : 1024;
    /* macOS 11.3's kernel for VMs has an iPhone's small range of addresses but asks for room for sixteen times the memory, as a Mac does, and panics. 2 GB, in pages of 16 KB. */
    const char *room_for_less = out->darwin && out->darwin < 2100 && !strstr(in->bootargs, "vm_compression_limit=") ? "vm_compression_limit=131072 " : "";
    if (snprintf((char *)ba + 108, (size_t)room, "%s%s%s", in->root_volume ? "" : "rd=md0 ", room_for_less, in->bootargs) >= room) FAIL("the kernel's arguments are too long");
    memcpy(ba + 108 + room + 12, &m->ram_size, 8);
    return 0;
}

const char *boot_symbol(const boot_layout *l, uint64_t pc) {
    for (int i = 0; i < l->nkexts; i++)
        if (pc >= l->kexts[i].lo && pc < l->kexts[i].hi) return l->kexts[i].name;
    return NULL;
}

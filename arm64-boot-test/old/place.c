#include "../src/loader.c"
#include "place.h"
#include "chip.h"
#include <fcntl.h>
#include <unistd.h>

/* The settings store as the kernels of macOS 11 read it: parts with a name each, "2common" and "2system" since macOS 12. Without one the kernel stops at a missing table of settings. */
static void set_settings(dt_node *chosen) {
    uint8_t *b = calloc(1, NVRAM_BANK);
    nvram_part(b, 0x5a, "nvram", 0x20);
    b[20] = 1;
    nvram_part(b + 0x20, 0x70, "common", 0x8000);
    nvram_part(b + 0x8020, 0x70, "system", 0x4000);
    nvram_part(b + 0xc020, 0x7f, "wwwwwwwwwwww", NVRAM_BANK - 0xc020);
    uint32_t low = 1, high = 0;
    for (size_t i = 20; i < NVRAM_BANK; i++) low = (low + b[i]) % 65521, high = (high + low) % 65521;
    low |= high << 16;
    memcpy(b + 16, &low, 4);
    dt_set(chosen, "nvram-proxy-data", b, NVRAM_BANK);
    dt_set32(chosen, "nvram-bank-size", NVRAM_BANK), dt_set32(chosen, "nvram-bank-count", 2), dt_set32(chosen, "nvram-current-bank", 0), dt_set32(chosen, "nvram-total-size", 2 * NVRAM_BANK);
    free(b);
}

int old_clock_waits;

/* The kernel gives a clock chip 30 s to show up before it goes on without one, and this machine has none. This finds the 30 beside the chip's name, "IORTC", and makes it 0. The time is then 1970,
 * unless host_answers_time() below works. */
static int no_clock_chip(uint8_t *k, size_t klen) {
    int found = 0;
    for (uint8_t *name = k; (name = memmem(name, klen - (size_t)(name - k), "\0IORTC", 7)); name++) {
        uint64_t at = (uint64_t)(name + 1 - k), name_va = 0, off = 32;
        for (int round = 0; round < 2; round++, off = 32)
            for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
                uint64_t va = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
                if (rd32(k + off) != LC_SEGMENT_64 || fo > klen || fs > klen - fo) continue;
                if (!round && at - fo < fs) name_va = va + at - fo;
                if (!round || !(rd32(k + off + 60) & 4)) continue;
                for (uint64_t p = 64; p + 72 <= fs; p += 4) {
                    uint32_t a = rd32(k + fo + p), b = rd32(k + fo + p + 4);
                    if ((a & 0x9f000000) != 0x90000000 || (b & 0xffc00000) != 0x91000000 || (b >> 5 & 31) != (a & 31)) continue;
                    int64_t page = (int64_t)((uint64_t)((a >> 5 & 0x7ffff) << 2 | (a >> 29 & 3)) << 43) >> 31;
                    if (((va + p) & ~0xfffull) + (uint64_t)page + (b >> 10 & 0xfff) != name_va) continue;
                    static const uint32_t parts[] = {0xd2800000 | 0xac00 << 5, 0xf2a00000 | 0xfc23 << 5, 0xf2c00000 | 6 << 5}; /* 30000000000, in nanoseconds */
                    int part = 0;
                    for (uint64_t q = p; q < p + 64; q += 4)
                        for (int i = 0; i < 3; i++) if ((rd32(k + fo + q) & ~31u) == parts[i]) part |= 1 << i;
                    for (uint64_t q = p; part == 7 && q < p + 64; q += 4) {
                        uint32_t w = rd32(k + fo + q);
                        for (int i = 0; i < 3; i++) if ((w & ~31u) == parts[i]) w &= ~(0xffffu << 5), memcpy(k + fo + q, &w, 4), found |= 1;
                    }
                    int calls = 0;
                    for (uint64_t q = p + 8; q < p + 40; q += 4) { /* the platform's driver: its second call after the name is the wait, and it goes on when that gives nothing */
                        const uint32_t nothing = 0xd2800000;
                        if (rd32(k + fo + q) >> 26 == 0x25 && ++calls == 2 && (rd32(k + fo + q + 4) & 0x7f00001f) == 0x34000000) memcpy(k + fo + q, &nothing, 4), found += 2;
                    }
                }
            }
    }
    return found;
}

int old_moved_register;
uint32_t old_spares[OLD_SPARES], old_answer;
bool old_quiet;

/* The kernel checks that the few instructions that write these registers are still there: it has them as numbers of 64 bits, put together by "movk", and stops for ever when they differ. AT's number, if it's such an
 * instruction for the register FROM, becomes the one for TO. */
static int move_number(uint8_t *at, uint32_t from, uint32_t to) {
    uint32_t high = rd32(at), low = rd32(at + 4);
    if (high >> 21 != 0xf2a00000 >> 21 || low >> 21 != 0xf2800000 >> 21 || (high ^ low) & 31) return 0;
    uint32_t w = (high >> 5 & 0xffff) << 16 | (low >> 5 & 0xffff);
    if (w >> 22 != 0xd5000000 >> 22 || !(w >> 20 & 1) || (1u << 15 | (w >> 5 & 0x7fff)) != (from | 1u << 15)) return 0;
    w = (w & ~(0x7fffu << 5)) | (to & 0x7fff) << 5;
    high = (high & ~(0xffffu << 5)) | (w >> 16) << 5, low = (low & ~(0xffffu << 5)) | (w & 0xffff) << 5;
    memcpy(at, &high, 4), memcpy(at + 4, &low, 4);
    return 1;
}

/* Every use of the register FROM in the kernel becomes one of TO, unless the kernel uses TO itself. Returns how many instructions changed. */
static int move_register(uint8_t *k, size_t klen, uint32_t from, uint32_t to) {
    int changed = 0;
    for (int round = 0; round < 2; round++) {
        uint64_t off = 32;
        for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
            uint64_t fo = rd64(k + off + 40), fs = rd64(k + off + 48);
            if (rd32(k + off) != LC_SEGMENT_64 || fo > klen || fs > klen - fo || !(rd32(k + off + 60) & 4)) continue;
            for (uint64_t p = 0; p + 4 <= fs; p += 4) {
                uint32_t w = rd32(k + fo + p);
                if (round && p + 8 <= fs) changed += move_number(k + fo + p, from, to);
                if (w >> 22 != 0xd5000000 >> 22 || !(w >> 20 & 1)) continue;
                uint32_t name = 1u << 15 | (w >> 5 & 0x7fff);
                if (!round && name == (to | 1u << 15)) return 0;
                if (round && name == (from | 1u << 15)) w = (w & ~(0x7fffu << 5)) | (to & 0x7fff) << 5, memcpy(k + fo + p, &w, 4), changed++;
            }
        }
    }
    return changed;
}

/* At its start the kernel reads the first of these registers until the chip says that the key it mixes into all others is there. Nothing says so once the register is just a number. */
static int no_key_wait(uint8_t *k, size_t klen, uint32_t at) {
    int found = 0;
    uint64_t off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || fo > klen || fs > klen - fo || !(rd32(k + off + 60) & 4)) continue;
        for (uint64_t p = 0; p + 12 <= fs; p += 4) {
            uint32_t w = rd32(k + fo + p), again = rd32(k + fo + p + 8);
            if (w >> 20 != (0xd5000000 | at << 5 | 1u << 21) >> 20 || (w >> 5 & 0x7fff) != (at & 0x7fff) || (again & 0x7fffffe0) != (0x34000000 | (0x7fffeu << 5))) continue;
            const uint32_t nothing = 0xd503201f;
            memcpy(k + fo + p + 8, &nothing, 4), found++;
        }
    }
    return found;
}

/* Every use of these registers goes: they read as 0, and what's written to them is dropped. */
static int cut_registers(uint8_t *k, size_t klen, const uint32_t *which, size_t n) {
    int changed = 0;
    uint64_t off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || fo > klen || fs > klen - fo || !(rd32(k + off + 60) & 4)) continue;
        for (uint64_t p = 0; p + 4 <= fs; p += 4) {
            uint32_t w = rd32(k + fo + p);
            if (w >> 22 != 0xd5000000 >> 22 || !(w >> 20 & 1)) continue;
            for (size_t j = 0; j < n; j++) {
                if ((1u << 15 | (w >> 5 & 0x7fff)) != which[j]) continue;
                const uint32_t instead = w >> 21 & 1 ? 0xd2800000 | (w & 31) : 0xd503201f; /* mov, 0 or nop */
                memcpy(k + fo + p, &instead, 4), changed++;
            }
        }
    }
    return changed;
}

/* Registers of the A12Z that newer processors don't have: each use leaves the VM, 3.2 million times in 6 s with Terminal. The kernel only wants to read back what it wrote, so four of them move to registers that it
 * doesn't use and that the processor keeps for each VM. Two of those are the last breakpoints for debuggers, which such a VM then lacks. The others count what programs do and never count anything here. */
static int answer_inside(uint8_t *k, size_t klen) {
    static const uint32_t written[] = {CHIP_REG(3, 4, 15, 0, 4), CHIP_REG(3, 4, 15, 2, 1), CHIP_REG(3, 4, 15, 2, 0), CHIP_REG(3, 4, 15, 2, 6)},
                          counters[] = {CHIP_REG(3, 2, 15, 0, 0), CHIP_REG(3, 2, 15, 1, 0), CHIP_REG(3, 1, 15, 0, 0), CHIP_REG(3, 1, 15, 1, 0)};
    int changed = cut_registers(k, klen, counters, sizeof counters / sizeof *counters);
    for (size_t i = 0, next = 0; i < sizeof written / sizeof *written; i++)
        for (int moved = 0; !moved && next < OLD_SPARES && old_spares[next]; next++) {
            if (!(old_spares[next] >> 14 & 1)) changed += cut_registers(k, klen, old_spares + next, 1);
            moved = move_register(k, klen, written[i], old_spares[next]);
            if (moved && !i) moved += no_key_wait(k, klen, old_spares[next]);
            changed += moved;
        }
    return changed;
}

int old_no_switch;

/* The A12Z lets each thread switch its own MAP_JIT memory between writable and runnable (S3_4_c15_c2_7), and the kernel says so to programs in the page they all share: a byte at 0x10c, the register's two values at 0x110
 * and 0x118. Newer processors lack that register, and a program that believes the page ends with an illegal instruction. The three stores get a zero, as in Apple's kernel for VMs. */
static int no_memory_switch(uint8_t *k, size_t klen) {
    enum { BYTE = 0x39000000 | 0x10c << 10, FIRST = 0xf9000000 | 0x110 / 8 << 10, SECOND = 0xf9000000 | 0x118 / 8 << 10, WITHOUT_NAMES = 0xfffffc00 };
    uint8_t *found[3] = {0};
    int places = 0;
    uint64_t off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || fo > klen || fs > klen - fo || !(rd32(k + off + 60) & 4)) continue;
        for (uint64_t p = 0; p + 32 <= fs; p += 4) {
            uint8_t *at = k + fo + p, *first = NULL, *second = NULL;
            if ((rd32(at) & WITHOUT_NAMES) != BYTE) continue;
            for (int j = 1; j < 8; j++) {
                uint32_t w = rd32(at + 4 * j) & WITHOUT_NAMES;
                if (w == (uint32_t)FIRST) first = at + 4 * j;
                if (w == (uint32_t)SECOND) second = at + 4 * j;
            }
            if (first && second) found[0] = at, found[1] = first, found[2] = second, places++;
        }
    }
    for (int i = 0; places == 1 && i < 3; i++) {
        uint32_t w = rd32(found[i]) | 31;
        memcpy(found[i], &w, 4);
    }
    return places;
}

int old_switch_answered;
uint64_t old_vectors;

/* WebKit in macOS 11 makes no code without that register, whatever the page says. So the kernel answers for it: an illegal instruction of a program first comes to a few instructions of ours, which see whether it reads
 * or writes S3_4_c15_c2_7, do the same with KEPT, a register that newer processors have and nothing else uses, and go on after it. Memory that is both writable and runnable is just that on these processors, so only
 * the number has to be kept. The kernel's own uses, which keep the number for each thread, move to KEPT too. Our instructions lie in the unused end of the kernel's code. */
static int answer_switch(uint8_t *k, size_t klen, uint32_t kept, uint64_t table) {
    enum { MOST = 72 + 64 * 4, SWITCH = CHIP_REG(3, 4, 15, 2, 7), ESR = CHIP_REG(3, 0, 5, 2, 0), ELR = CHIP_REG(3, 0, 4, 0, 1), PAR = CHIP_REG(3, 0, 7, 4, 0) };
    const uint32_t GO = table ? 32 : 19, BACK = GO + 6, END = BACK + (table ? 9 : 0), OUT = END + 5, FIRST = (OUT + 5) & ~3u, LEN = FIRST + 64 * 4;
    uint64_t fo = 0, size = 0, va = 0, vectors = 0, off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        if (rd32(k + off) != LC_SEGMENT_64 || strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16)) continue;
        va = rd64(k + off + 24), fo = rd64(k + off + 40), size = rd64(k + off + 48);
    }
    if (!size || fo > klen || size > klen - fo) return 0;
    uint8_t *code = k + fo;
    for (uint64_t p = 0; p + 20 <= size && !vectors; p += 4) {
        uint32_t page = rd32(code + p), add = rd32(code + p + 4), r = add & 31, next = p + 8;
        while (next < p + 16 && (rd32(code + next) & 0xbf2003ff) == (0x8b000000 | r << 5 | r)) next += 4; /* from the kernel's place in memory to its address */
        if ((page & 0x9f000000) != 0x90000000 || add >> 22 != 0x91000000 >> 22 || (add >> 5 & 31) != (page & 31) || rd32(code + next) != (0xd518c000 | r)) continue;
        int64_t pages = (int64_t)((uint64_t)((page >> 5 & 0x7ffff) << 2 | (page >> 29 & 3)) << 43) >> 43;
        uint64_t at = ((va + p) & ~0xfffull) + (uint64_t)(pages * 4096) + (add >> 10 & 0xfff) - va;
        bool all = !(at & 0x7ff) && at < size && size - at >= 0x800;
        for (int i = 0; all && i < 12; i++) all = rd32(code + at + 0x80 * i) >> 26 == 5 && rd32(code + at + 0x80 * i) & 0x3ffffff; /* those of the early start lead to themselves */
        if (all) vectors = at;
    }
    uint64_t end = size;
    while (end && !code[end - 1]) end--;
    end = (end + 64 + 63) & ~63ull;
    if (!vectors || end > size || size - end < LEN * 4) return 0;
    old_vectors = vectors;
    uint8_t *entry = code + vectors + 0x400;
    uint64_t next = vectors + 0x400 + (uint64_t)((int64_t)((uint64_t)(rd32(entry) & 0x3ffffff) << 38) >> 36);
#define BR(op, from, to) ((op) | ((uint32_t)((int64_t)((to) - (from)) >> 2) & 0x3ffffff))
#define AWAY(op, from) ((op) | (OUT - (from)) << 5)
#define MRS(r, t) (0xd5200000u | (r) << 5 | (t))
#define MSR(r, t) (0xd5000000u | (r) << 5 | (t))
    const uint32_t begin[19] = {
        0xa9bf07e0,                     /* stp x0, x1, [sp, #-16]! */
        MRS(ESR, 0), 0xd35afc00,        /* lsr x0, x0, #26 */
        0xf100001f, 0xfa581804,         /* cmp x0, #0; ccmp x0, #0x18, #4, ne */
        AWAY(0x54000001, 5),            /* b.ne: neither an unknown instruction nor a register that the program may not use */
        MRS(ELR, 0), 0xd5087840,        /* at s1e0r, x0 */
        0xd5033fdf, MRS(PAR, 1),        /* isb */
        AWAY(0x37000001, 10),           /* tbnz x1, #0: the program can't read its own instruction */
        0xb8400800,                     /* ldtr w0, [x0] */
        0x52800001 | (MSR(SWITCH, 0) & 0xffff) << 5, 0x72a00001 | (MSR(SWITCH, 0) >> 16) << 5, 0x4a010000, /* w0 = instruction ^ "msr S3_4_c15_c2_7, x0" */
        0x528003e1, 0x72a00401, 0x6a21001f, /* bics wzr, w0, #0x20001f: may differ in the program's register and the direction */
        AWAY(0x54000001, 18),
    }, go[6] = {
        0xd3555401, 0xb37b0020, 0x92401400, /* x0 = direction << 5 | register */
        0x10000001 | (FIRST - GO - 3) << 5, 0x8b001021, 0xd61f0020, /* to the table's entry */
    }, find[5] = {
        MRS(CHIP_REG(3, 0, 13, 0, 4), 0), 0, 0, 0xd3493801, 0x8b011042, /* x0 = the thread, x2 = its place: adrp x2; add x2, x2, #; ubfx x1, x0, #9, #6; add x2, x2, x1, lsl #4 */
    }, end_with[5] = {MRS(ELR, 0), 0x91001000, MSR(ELR, 0), 0xa8c107e0, 0xd69f03e0};
    uint32_t c[MOST];
    for (uint32_t i = 0; i < LEN; i++) c[i] = 0xd503201f;
    memcpy(c, begin, sizeof begin), memcpy(c + GO, go, sizeof go);
    if (table) { /* this kernel keeps no number for each thread, so ours are in 64 places in its memory: the thread, its number */
        uint32_t *load = c + 19, *save = c + BACK;
        load[0] = 0xa9bf0fe2, load[1] = 0xf81f0fe0; /* stp x2, x3, [sp, #-16]!; str x0, [sp, #-16]! */
        memcpy(load + 2, find, sizeof find);
        load[7] = 0xa9400c41, load[8] = 0xeb00003f, load[9] = 0x9a9f0063, load[10] = MSR(kept, 3); /* ldp x1, x3, [x2]; cmp x1, x0; csel x3, x3, xzr, eq */
        load[11] = 0xf84107e0, load[12] = 0xa8c10fe2;
        save[0] = 0xa9bf0fe2;
        memcpy(save + 1, find, sizeof find);
        save[6] = MRS(kept, 3), save[7] = 0xa9000c40, save[8] = 0xa8c10fe2; /* stp x0, x3, [x2] */
        for (uint32_t *at = load + 3; at; at = at == load + 3 ? save + 2 : NULL) {
            uint64_t here = va + end + (uint64_t)(at - c) * 4, pages = (table >> 12) - (here >> 12);
            at[0] = 0x90000002 | (uint32_t)(pages & 3) << 29 | (uint32_t)(pages >> 2 & 0x7ffff) << 5, at[1] = 0x91000042 | (uint32_t)(table & 0xfff) << 10;
        }
    }
    memcpy(c + END, end_with, sizeof end_with);
    c[OUT] = 0xa8c107e0, c[OUT + 1] = BR(0x14000000, end + (OUT + 1) * 4, next); /* as Apple wrote it */
    for (uint32_t t = 0; t < 64; t++) {
        uint32_t *e = c + FIRST + 4 * t, r = t & 31, at = FIRST + 4 * t, n = 0;
        bool read = t & 32;
        if (r < 2 && !read) e[n++] = 0xf94003e1 | r << 10;
        if (r < 31 || !read) e[n++] = read ? MRS(kept, r < 2 ? 1 : r) : MSR(kept, r < 2 ? 1 : r);
        if (r < 2 && read) e[n++] = 0xf90003e1 | r << 10;
        e[n] = 0x14000000 | ((BACK - (at + n)) & 0x3ffffff);
    }
    if (!table && !move_register(k, klen, SWITCH, kept)) return 0;
    memcpy(code + end, c, LEN * 4);
    uint32_t b = BR(0x14000000, vectors + 0x400, end);
    memcpy(entry, &b, 4);
    return 1;
}

/* The kernels for VMs tell programs that there's no such switch, and WebKit in macOS 11 stops there too. These get the three values of an A12Z in the shared page, by a call to instructions of ours in place of the three
 * stores, and the answer above. */
int vm_answer_switch(uint8_t *k, size_t klen, uint32_t kept) {
    enum { ZERO_BYTE = 0x3900011f | 0x10c << 10, ZERO_FIRST = 0xf900011f | 0x110 / 8 << 10, ZERO_SECOND = 0xf900011f | 0x118 / 8 << 10 }; /* strb wzr, [x8, #0x10c], str xzr, [x8, #...] */
    static const uint32_t values[] = {0xd28eeec9, 0xf2a22209, 0xf2ceeee9, 0xf2e64649, 0xf9008909, 0xf2a24209, 0xf9008d09, 0x52800029, 0x39043109, 0xd65f03c0}, nothing = 0xd503201f;
    uint64_t base = 0, va = 0, fo = 0, size = 0, table = 0, kernel = 0, off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint32_t kind = rd32(k + off);
        if (kind == LC_SEGMENT_64 && !strncmp((const char *)k + off + 8, "__TEXT", 16)) base = rd64(k + off + 24);
        if (kind == LC_SEGMENT_64 && !strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16)) va = rd64(k + off + 24), fo = rd64(k + off + 40), size = rd64(k + off + 48);
        if (kind == LC_FILESET_ENTRY && rd32(k + off + 24) < 4096 && !strcmp((const char *)k + off + rd32(k + off + 24), "com.apple.kernel")) kernel = rd64(k + off + 16);
    }
    if (!base || !size || fo != va - base || fo > klen || size > klen - fo || !kernel || kernel > klen - 4096) return 0;
    uint64_t at = kernel + 32;
    for (uint32_t i = 0; i < rd32(k + kernel + 16) && at + 72 <= klen; i++, at += rd32(k + at + 4)) {
        if (rd32(k + at) != LC_SEGMENT_64 || strncmp((const char *)k + at + 8, "__DATA", 16)) continue;
        uint64_t end = 0, whole = rd64(k + at + 24) + rd64(k + at + 32);
        for (uint32_t j = 0; j < rd32(k + at + 64); j++) {
            uint64_t last = rd64(k + at + 72 + 80 * j + 32) + rd64(k + at + 72 + 80 * j + 40);
            if (last > end) end = last;
        }
        end = (end + 63) & ~63ull;
        if (end && end + 1024 <= whole) table = end;
    }
    uint8_t *code = k + fo, *stores = NULL;
    int places = 0;
    for (uint64_t p = 0; p + 20 <= size; p += 4)
        if (rd32(code + p) == ZERO_BYTE && rd32(code + p + 8) == ZERO_FIRST && rd32(code + p + 16) == ZERO_SECOND) stores = code + p, places++;
    if (!table || places != 1 || !answer_switch(k, klen, kept, table)) return 0;
    uint64_t end = size;
    while (end && !code[end - 1]) end--;
    end = (end + 64 + 63) & ~63ull;
    if (end + sizeof values > size) return 0;
    memcpy(code + end, values, sizeof values);
    uint32_t call = BR(0x94000000, (uint64_t)(stores - code), end);
    memcpy(stores, &call, 4);
    for (int i = 1; i < 5; i++) memcpy(stores + 4 * i, &nothing, 4);
    return 1;
}

/* The kernel's code and, in END, where its unused end begins. */
static uint8_t *all_code(uint8_t *k, size_t klen, uint64_t *size, uint64_t *end) {
    uint64_t fo = 0, off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == LC_SEGMENT_64 && !strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16)) fo = rd64(k + off + 40), *size = rd64(k + off + 48);
    if (!*size || fo > klen || *size > klen - fo) return NULL;
    *end = *size;
    while (*end && !k[fo + *end - 1]) --*end;
    *end = (*end + 64 + 63) & ~63ull;
    return k + fo;
}

int old_idle_left_out;

/* When nothing changes for 50 ms, the window server of macOS 11.4 to 11.7 hands over an idle picture, meant for screens that can show their picture again to save power. In a VM nobody draws that picture,
 * so the screen would show an older or a black one. Such a swap carries the mark 8 (at 0x244). Where the screen's driver for VMs passes on a swap's picture, a few instructions of ours in the unused end of the
 * kernel's code leave out one with that mark. The swap itself still completes. */
int no_idle_pictures(uint8_t *k, size_t klen) {
    uint64_t size = 0, place = 0, end;
    uint8_t *code = all_code(k, klen, &size, &end);
    if (!code) return 0;
    int places = 0;
    for (uint64_t p = 0; p + 20 <= size; p += 4) /* ldr w9, [x8, #0x230]; tbz w9, #0, no picture; ldr x1, [x8, #0x5a8]; cbz x1, no picture; ldr x2, [x8, #0x5d8] */
        if (rd32(code + p) == 0xb9423109 && (rd32(code + p + 4) & 0xfff8001f) == 0x36000009 && rd32(code + p + 8) == 0xf942d501 && rd32(code + p + 12) >> 24 == 0xb4 && rd32(code + p + 16) == 0xf942ed02) place = p + 4, places++;
    uint64_t none = place + (uint64_t)((int64_t)((uint64_t)(rd32(code + place) >> 5 & 0x3fff) << 50) >> 48);
    if (places != 1 || none >= size || end + 20 > size) return 0;
    const uint32_t c[5] = {0x36000089, 0xb9424511, 0x37180051, BR(0x14000000, end + 12, place + 4), BR(0x14000000, end + 16, none)}; /* tbz w9, #0; ldr w17, [x8, #0x244]; tbnz w17, #3 */
    memcpy(code + end, c, sizeof c);
    uint32_t b = BR(0x14000000, place, end);
    memcpy(code + place, &b, 4);
    return 1;
}

int old_swaps_taken;

/* The screen's driver of 11.3 and later takes a new picture as a record of 628 bytes. The library of 11.0.1 to 11.2.3 sends 612: 11.3 put 16 bytes for its own diagnosis in at 0x40, just before the swap's
 * number, and changed nothing else. Where such a driver is lent to an older release, instructions of ours take the shorter record and pass on the longer one, with zeros in the new place. */
int older_swaps(uint8_t *k, size_t klen) {
    enum { LONG = 0xf109d15f, SIGN = 0xd503237f, T = 2 }; /* cmp x10, #0x274; pacibsp */
    uint64_t size = 0, end, place = 0;
    uint8_t *code = all_code(k, klen, &size, &end);
    int places = 0;
    for (uint64_t p = 64; code && p + 4 <= size; p += 4) {
        if (rd32(code + p) != LONG) continue;
        for (uint64_t q = p - 4; q >= p - 64; q -= 4) if (rd32(code + q) == SIGN) { place = q, places++; break; }
    }
    const uint32_t c[] = {
        0x7109905f, 0x54000060,                          /* cmp w2, #0x264; b.eq to the fifth */
        SIGN, BR(0x14000000, end + 12, place + 4),       /* as Apple wrote it */
        SIGN, 0xa9bf7bfd, 0x910003fd, 0xd10a03ff,        /* stp x29, x30, [sp, #-16]!; mov x29, sp; sub sp, sp, #0x280 */
        0x910003e9, 0xd280000a,                          /* mov x9, sp; mov x10, #0 */
        0xb86a682b, 0xf101015f, 0x54000041, 0xa8817d3f,  /* ldr w11, [x1, x10]; cmp x10, #0x40; b.ne over the next; stp xzr, xzr, [x9], #16 */
        0xb800452b, 0x9100114a, 0xf109915f, 0x54ffff21,  /* str w11, [x9], #4; add x10, x10, #4; cmp x10, #0x264; b.ne to the ldr */
        0x910003e1, 0x52804e82, BR(0x94000000, 20 * 4, T * 4), /* mov x1, sp; mov w2, #0x274; the driver's own function */
        0x910a03ff, 0xa8c17bfd, 0xd65f0fff,              /* add sp, sp, #0x280; ldp x29, x30, [sp], #16; retab */
    };
    if (places != 1 || end + sizeof c > size) return 0;
    memcpy(code + end, c, sizeof c);
    uint32_t b = BR(0x14000000, place, end);
    memcpy(code + place, &b, 4);
    return 1;
}

int old_time;

/* What the kernel asks for the time, which would ask the clock chip: it reads the host's time from a register of ours instead. */
static int host_answers_time(uint8_t *k, size_t klen) {
    static const uint32_t c[] = {
        0xd5200008 | HOST_TIME << 5, 0xd2994009, 0xf2a77349, /* mrs x8, the time; mov x9, #1000000000 */
        0x9ac9090a, 0x9b09a148, 0xf900002a, 0xb9000048,      /* udiv x10, x8, x9; msub x8, x10, x9, x8; str x10, [x1]; str w8, [x2] */
        0x52800000, 0xd65f03c0,                              /* mov w0, #0; ret */
    };
    uint64_t off = 32, va, at;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 32 <= klen; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == 0x80000035 && (at = code_of(k, klen, rd64(k + off + 16), "__ZN10AppleARMPE15getUTCTimeOfDayEPmPj", sizeof c, &va))) return memcpy(k + at, c, sizeof c), 1;
    return 0;
}

int old_built_in, old_no_store;

/* A whole system's start looks for its helper volumes on the disk that a Mac has built in, and finds that disk by a mark on its driver, which the driver for plain disks doesn't set. This adds a second
 * entry for that driver to the kernel's list, for the disk in slot SLOT alone and with the mark. The room comes from the spaces between that entry and the next. */
static int built_in_disk(char *k, size_t klen, const char *slot) {
    static const char name[] = "<key>AppleVirtIOBlock</key>", last[] = "<key>_PrelinkBundlePath</key>";
    char more[320], *at = memmem(k, klen, name, sizeof name - 1), *end = at ? memmem(at, klen - (size_t)(at - k), last, sizeof last - 1) : NULL;
    if (!end || end - at > 0x4000) return 0;
    size_t room = (size_t)(end - at), used = 0, n = (size_t)snprintf(more, sizeof more, "<key>IOProbeScore</key><integer>1000</integer><key>EmbeddedDeviceTypeRoot</key><true/><key>IOParentMatch</key><dict><key>IOLocationMatch</key><string>%s</string></dict></dict>", slot);
    char *text = malloc(room), *new = NULL;
    for (size_t i = 0; i < room; i++) {
        size_t next = i;
        while (next < room && strchr(" \t\n", at[next])) next++;
        if (next > i && i && at[i - 1] == '>' && next < room && at[next] == '<') i = next;
        if (next > i && next == room && i && at[i - 1] == '>') break;
        text[used++] = at[i];
    }
    char *first = text + sizeof name - 1, *stop = memmem(first, used - sizeof name + 1, "</dict>", 7);
    size_t one = stop ? (size_t)(stop - first) : 0, key = sizeof "<key>AppleVirtIOBuiltIn</key>" - 1;
    if (one && !memmem(first + 1, one, "<dict>", 6) && used + key + one + n <= room && (new = malloc(room))) {
        size_t o = 0, head = (size_t)(stop + 7 - text);
        memset(new, '\n', room);
        memcpy(new, text, head), o = head;
        memcpy(new + o, "<key>AppleVirtIOBuiltIn</key>", key), o += key;
        memcpy(new + o, first, one), o += one;
        memcpy(new + o, more, n), o += n;
        memcpy(new + o, text + head, used - head);
        memcpy(at, new, room);
    }
    int made = new != NULL;
    free(text), free(new);
    return made;
}

/* Drivers that wait for the store of the Mac's settings, which this machine hands over in the device tree instead: they start with the others. */
static int no_settings_store(char *k, size_t klen) {
    static const char key[] = "<key>IOResourceMatch</key>", was[] = "<string>IONVRAM</string>", now[] = "<string>IOKit</string>  ";
    int found = 0;
    for (char *at = k; (at = memmem(at, klen - (size_t)(at - k), key, sizeof key - 1));) {
        at += sizeof key - 1;
        while (strchr(" \t\n", *at)) at++;
        if (!memcmp(at, was, sizeof was - 1)) memcpy(at, now, sizeof now - 1), found++;
    }
    return found;
}

int old_no_cipher;

/* The address in the file of a function of any driver, by its name, with at least LEN bytes. */
static uint8_t *driver_code(uint8_t *k, size_t klen, const char *name, uint64_t len, uint64_t *va) {
    uint64_t off = 32, at;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 32 <= klen; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == 0x80000035 && (at = code_of(k, klen, rd64(k + off + 16), name, len, va))) return k + at;
    return NULL;
}

/* What the pair of instructions at P, whose address is VA, makes the address of, with LEN bytes there, or NULL. One instruction alone (adr) can do it too. */
static uint8_t *made_at(uint8_t *k, size_t klen, const uint8_t *p, uint64_t va, size_t len) {
    uint32_t a = rd32(p), b = rd32(p + 4);
    bool near = (a & 0x9f000000) == 0x10000000;
    if (!near && ((a & 0x9f000000) != 0x90000000 || (b & 0xffc00000) != 0x91000000 || (b >> 5 & 31) != (a & 31))) return NULL;
    uint64_t off = 32, to = near ? va + (uint64_t)((int64_t)((uint64_t)((a >> 5 & 0x7ffff) << 2 | (a >> 29 & 3)) << 43) >> 43) : (va & ~0xfffull) + (uint64_t)((int64_t)((uint64_t)((a >> 5 & 0x7ffff) << 2 | (a >> 29 & 3)) << 43) >> 31) + (b >> 10 & 0xfff);
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t sva = rd64(k + off + 24), fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) == LC_SEGMENT_64 && to >= sva && to - sva < fs && fo + (to - sva) + len <= klen) return k + fo + (to - sva);
    }
    return NULL;
}

static bool points_at(uint8_t *k, size_t klen, const uint8_t *p, uint64_t va, const char *text) {
    const char *at = (const char *)made_at(k, klen, p, va, 64);
    return at && !strcmp(at, text);
}

static bool strstr_within(const char *all, size_t n, const char *what) {
    size_t len = strlen(what);
    for (size_t i = 0; i + len <= n && all[i]; i++) if (!memcmp(all + i, what, len)) return true;
    return false;
}

/* Newer processors raise an exception when a pointer's signature is wrong (FEAT_FPAC). Apple's public sources handle its class from macOS 12.3 on; those of macOS 11 stop the whole system, for a fault in one program.
 * Here the class goes where the one for unknown instructions goes: a program is ended with a report, and the kernel still stops for a fault of its own. The entry for the class, in the table of
 * branches before the text that such a kernel ends with, gets the other one's number. 0 if there's no such table, or a kernel that knows the class. */
int wrong_signature_ends_program(uint8_t *k, size_t klen) {
    enum { UNKNOWN = 0, CALL = 0x15, REGISTER = 0x18, SIGNATURE = 0x1c, FETCH = 0x20, FETCH_IN_KERNEL = 0x21, DATA = 0x24, ALL = 0x3d };
    static const uint8_t nobody[] = {0x02, 0x0b, 0x19, 0x1b, 0x1d, 0x23, 0x27, 0x36}, known[] = {CALL, REGISTER, FETCH, FETCH_IN_KERNEL, DATA};
    uint64_t size = 0, end, va = 0, off = 32;
    uint8_t *code = all_code(k, klen, &size, &end), *found = NULL;
    size_t wide = 0;
    int places = 0;
    for (uint32_t i = 0; code && i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4))
        if (rd32(k + off) == LC_SEGMENT_64 && !strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16)) va = rd64(k + off + 24);
    for (uint64_t p = 0; code && p + 8 <= size; p += 4) {
        const char *text = (const char *)made_at(k, klen, code + p, va + p, 64);
        if (!text || !strstr_within(text, 64, "Unsupported synchronous exception")) continue;
        for (uint64_t q = p; q > 64 && q + 0x1000 > p; q -= 4) {
            if ((rd32(code + q) & 0xfffffc1f) != 0xd61f0000) continue; /* br */
            for (uint64_t l = q - 4; l >= q - 24; l -= 4) {
                uint32_t w = rd32(code + l) & 0xffe00c00, n = rd32(code + l) >> 5 & 31;
                size_t each = w == 0xb8a00800 ? 4 : w == 0x78600800 ? 2 : w == 0x38600800 ? 1 : 0; /* ldrsw, ldrh, ldrb [Xn, Xm] */
                for (uint64_t a = l - 4; each && a >= l - 32; a -= 4) {
                    uint8_t *t = (rd32(code + a) & 31) == n ? made_at(k, klen, code + a, va + a, ALL * each) : NULL;
                    if (!t) continue;
                    bool fits = true;
                    for (size_t i = 0; i < sizeof nobody; i++) fits = fits && !memcmp(t + nobody[i] * each, t + SIGNATURE * each, each);
                    for (size_t i = 0; i < sizeof known; i++) fits = fits && memcmp(t + known[i] * each, t + SIGNATURE * each, each) && memcmp(t + known[i] * each, t + UNKNOWN * each, each);
                    if (fits && memcmp(t + UNKNOWN * each, t + SIGNATURE * each, each) && t != found) found = t, wide = each, places++;
                }
            }
        }
    }
    if (places != 1) return 0;
    memcpy(found + SIGNATURE * wide, found + UNKNOWN * wide, wide);
    return 1;
}

/* The chip's own cipher has a secret key that no software sees. This machine hasn't got one, and two drivers wait for it: the checker of Apple's tickets, which stops the kernel after 42 s, and the
 * store of the key store's data, without which no password can be set. Each only makes a secret of its own unreadable with it, and in a VM there is no secret of a chip to keep.
 * 1: the checker's start leaves out the waits for the cipher and for the settings store. 2: its seeds stay as they are. 3: when they can't be kept for the next start, it goes on
 * with new ones, as it does for a full or broken store. 4: the store's key stays zero. */
static int no_cipher(uint8_t *k, size_t klen) {
    enum { START = 900, COMMIT = 580 };
    uint64_t va;
    uint8_t *f = driver_code(k, klen, "__ZN11AppleImage45startEP9IOService", START, &va);
    uint64_t from = 0, store = 0, to = 0;
    for (uint64_t p = 0, calls = 0; f && p < START - 4 && !to; p += 4) {
        if (!from) { if (points_at(k, klen, f + p, va + p, "IOAESAccelerator")) from = p; }
        else if (!store) { if (points_at(k, klen, f + p, va + p, "IONVRAM")) store = p; }
        else if ((rd32(f + p) & 0xfffffc00) == 0xd73f0800 && ++calls == 2) to = p + 4;
    }
    uint64_t commit_va, refused = 0, unknown = 0;
    uint8_t *seed = driver_code(k, klen, "__img4_entangle_seed_with_uid1", 16, &va), *key = driver_code(k, klen, "__ZN24AppleVirtualPlatformXART14initialize_keyEv", 8, &va);
    uint8_t *commit = driver_code(k, klen, "__img4_nonce_commit", COMMIT, &commit_va);
    for (uint64_t p = 0, block = 0, stored = 0; commit && p < COMMIT && !unknown; p += 4) {
        uint32_t w = rd32(commit + p);
        if (w >> 26 == 5) block = p + 4;
        if (points_at(k, klen, commit + p, commit_va + p, "nonce-seeds")) stored = p;
        if (stored && !refused && (w & 0xff00001f) == 0x35000000) refused = p;
        if (points_at(k, klen, commit + p, commit_va + p, "unknown device error; personalizations will be invalidated at next boot")) unknown = block;
    }
    if (!to || !seed || !unknown || !refused || !key) return 0;
    static const uint32_t same[] = {0xa9402408, 0xa9002428, 0x52800000, 0xd65f03c0}, nothing[] = {0x52800000, 0xd65f03c0}; /* ldp x8, x9, [x0]; stp x8, x9, [x1]; mov w0, #0; ret */
    uint32_t over = 0x14000000 | (uint32_t)((to - from) / 4), on = 0x35000000 | (uint32_t)((unknown - refused) / 4) << 5;
    memcpy(f + from, &over, 4), memcpy(seed, same, sizeof same), memcpy(commit + refused, &on, 4), memcpy(key, nothing, sizeof nothing);
    return 1;
}

/* When memory runs short, this kernel packs pages with two instructions that Apple's chips don't give to a VM, and panics. In front of each it asks whether the chip has them and else uses
 * ordinary ones. Here it always does the latter. */
int old_packs_itself;
static int packs_itself(uint8_t *k, size_t klen) {
    enum { PACK = 0x00200800, UNPACK = 0x00200c00, NEAR = 6 };
    int found = 0;
    uint64_t off = 32;
    for (uint32_t i = 0; i < rd32(k + 16) && off + 72 <= klen; i++, off += rd32(k + off + 4)) {
        uint64_t fo = rd64(k + off + 40), fs = rd64(k + off + 48);
        if (rd32(k + off) != LC_SEGMENT_64 || strncmp((const char *)k + off + 8, "__TEXT_EXEC", 16) || fo > klen || fs > klen - fo) continue;
        for (uint64_t p = 4 * NEAR; p + 4 <= fs; p += 4) {
            uint32_t w = rd32(k + fo + p) & ~0x3ffu;
            if (w != PACK && w != UNPACK) continue;
            for (uint64_t q = p - 4; q >= p - 4 * NEAR; q -= 4) {
                uint32_t b = rd32(k + fo + q);
                if ((b & 0xff000000) != 0x35000000) continue; /* cbnz wN */
                b = 0x14000000 | ((uint32_t)((int32_t)(b << 8) >> 13) & 0x3ffffff);
                memcpy(k + fo + q, &b, 4), found++;
                break;
            }
        }
    }
    return found;
}

int old_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out, uint64_t readonly[2]) {
    memset(out, 0, sizeof *out);
    if (place_kernel(m, in, ram, out)) return -1;
    if (out->darwin / 100 != 20) FAIL("this isn't a kernel of macOS 11");
    out->tc_pa = out->kc_pa - ALIGN(in->trustcache.len + 8, PAGE);
    out->load_start = out->tc_pa - PAGE;
    uint32_t head[2] = {1, 8};
    memcpy(AT(out->tc_pa), head, 8);
    if (in->trustcache.len) memcpy(AT(out->tc_pa) + 8, in->trustcache.data, in->trustcache.len);
    readonly[0] = out->tc_pa, readonly[1] = out->kc_pa + out->kc_size;
    if (!in->sites) {
        old_clock_waits = no_clock_chip(AT(out->kc_pa), out->kc_size);
        old_time = getenv("UVM_HOST_TIME") && !atoi(getenv("UVM_HOST_TIME")) ? 0 : host_answers_time(AT(out->kc_pa), out->kc_size);
        if (getenv("UVM_FULL")) old_built_in = built_in_disk((char *)AT(out->kc_pa), out->kc_size, "0,2"), old_no_store = no_settings_store((char *)AT(out->kc_pa), out->kc_size), old_no_cipher = no_cipher(AT(out->kc_pa), out->kc_size);
        old_moved_register = old_spares[0] ? answer_inside(AT(out->kc_pa), out->kc_size) : 0;
        old_switch_answered = old_answer ? answer_switch(AT(out->kc_pa), out->kc_size, old_answer, 0) : 0;
        old_no_switch = old_switch_answered ? 0 : no_memory_switch(AT(out->kc_pa), out->kc_size);
        old_packs_itself = packs_itself(AT(out->kc_pa), out->kc_size);
        old_idle_left_out = no_idle_pictures(AT(out->kc_pa), out->kc_size);
        old_swaps_taken = out->darwin < 2004 ? older_swaps(AT(out->kc_pa), out->kc_size) : 0;
    }
    const uint8_t *k = in->kernel.data, *c = k + 32;
    uint64_t base = 0;
    uint32_t commands, size;
    memcpy(&commands, k + 16, 4);
    for (uint32_t i = 0; i < commands; i++, c += size) {
        uint32_t kind;
        uint64_t va;
        memcpy(&kind, c, 4), memcpy(&size, c + 4, 4), memcpy(&va, c + 24, 8);
        if (kind != 0x19) continue;
        if (!strncmp((const char *)c + 8, "__TEXT", 16)) base = va;
        if (base && !strncmp((const char *)c + 8, "__PRELINK_INFO", 16)) readonly[1] = out->kc_pa + (va - base);
    }
    if (!in->sites) find_counted_twice(k, in->kernel.len, base, out);
    else if (in->counted_at) out->counted_va = out->kc_va + in->counted_at;

    const uint64_t panic_pa = m->ram_base + m->ram_size - 0x1000000, usable = panic_pa - (in->graphics ? VRAM : 0) - m->ram_base;
    out->dt_pa = out->kc_pa + out->kc_size;
    old_card = in->graphics;
    out->vram_size = in->graphics ? VRAM : 0;
    for (uint32_t i = 0; i < 2 && in->graphics; i++) out->graphics[i].pa = CHIP_BASE + CHIP_CARD + i * CHIP_CARD_SIZE, out->graphics[i].len = CHIP_CARD_SIZE, out->graphics[i].irq = CHIP_CARD_LINE + i;
    old_quiet = strstr(in->bootargs, "serial=0") != NULL;
    dt_node *root = old_tree(m->cpus), *chosen = dt_ensure(root, "chosen"), *map = dt_ensure(root, "chosen/memory-map"), *cpu = dt_path(root, "cpus/cpu0");
    dt_set64(chosen, "dram-base", m->ram_base), dt_set64(chosen, "dram-size", m->ram_size);
    dt_set(chosen, "random-seed", in->seed, sizeof in->seed), dt_set32(chosen, "embedded-panic-log-size", 0x1fc000);
    static const char *const ones[] = {"secure-boot", "effective-security-mode-ap", "effective-production-status-ap", "security-domain", "mix-n-match-prevention-status", "production-cert",
                                       "certificate-security-mode", "certificate-production-status", "chip-epoch"};
    for (size_t i = 0; i < sizeof ones / sizeof *ones; i++) dt_set32(chosen, ones[i], 1);
    dt_set64(chosen, "unique-chip-id", in->machine_id);
    dt_set(chosen, "boot-nonce", in->seed, 8), dt_set(chosen, "boot-manifest-hash", in->seed + 8, 48);
    dt_setstr(chosen, "firmware-version", "uvm-boot-test"), dt_setstr(chosen, "system-firmware-version", "uvm-boot-test");
    set_settings(chosen);
    if (in->root_volume) dt_set_root(root, in->root_volume);
    dt_node *asmb = dt_ensure(root, "chosen/asmb");
    dt_set64(asmb, "lp-sip0", in->sip_flags), dt_set32(asmb, "lp-sip1", (in->sip_flags & 0x800) != 0);
    dt_setrange(dt_ensure(root, "memory"), "reg", m->ram_base, m->ram_size);
    dt_setrange(dt_ensure(root, "pram"), "reg", panic_pa, 0x1fc000);
    if (in->graphics) dt_setrange(dt_ensure(root, "vram"), "reg", panic_pa - VRAM, VRAM);
    dt_set32(dt_ensure(root, "product"), "device-colors", 0); /* as in loader.c */
    dt_set64(cpu, "timebase-frequency", m->timebase); /* the kernel reads 8 bytes */
    for (int round = 0; round < 2; round++) {
        dt_setrange(map, "TrustCache", out->tc_pa, in->trustcache.len + 8);
        dt_setrange(map, "DeviceTree", out->dt_pa, out->dt_size);
        dt_setrange(map, "BootArgs", out->bootargs_pa, PAGE);
        if (in->ramdisk.len && !in->root_volume) dt_setrange(map, "RAMDisk", out->ramdisk_pa, in->ramdisk.len);
        if (in->graphics && in->fine) dt_set32(dt_ensure(root, "arm-io/gfx"), "dot-pitch", FINE_SCREEN);
        set_values(root, in->tree_values);
        out->dt_size = dt_size(root);
        out->bootargs_pa = out->dt_pa + ALIGN(out->dt_size, PAGE);
        out->ramdisk_pa = out->bootargs_pa + PAGE;
        out->top_pa = out->ramdisk_pa + ALIGN(in->ramdisk.len, PAGE);
    }
    bool fits = out->top_pa + 0x10000000 <= m->ram_base + usable;
    if (fits) dt_write(root, AT(out->dt_pa));
    dt_free(root);
    if (!fits) FAIL("the guest has too little memory");
    if (in->ramdisk.len && !in->ramdisk_elsewhere) memcpy(AT(out->ramdisk_pa), in->ramdisk.data, in->ramdisk.len);

    uint8_t *ba = AT(out->bootargs_pa);
    uint16_t rev[2] = {2, 2};
    uint64_t dt_va = out->dt_pa - m->ram_base + out->virt_base;
    uint32_t dt_len = (uint32_t)out->dt_size;
    memcpy(ba, rev, 4), memcpy(ba + 8, &out->virt_base, 8), memcpy(ba + 16, &m->ram_base, 8), memcpy(ba + 24, &usable, 8), memcpy(ba + 32, &out->top_pa, 8);
    memcpy(ba + 96, &dt_va, 8), memcpy(ba + 104, &dt_len, 4), memcpy(ba + 728, &m->ram_size, 8);
    if (snprintf((char *)ba + 108, 608, "%s%s%s", in->ramdisk.len && !in->root_volume ? "rd=md0 " : "", strstr(in->bootargs, "vm_compression_limit=") ? "" : "vm_compression_limit=131072 ", in->bootargs) >= 608) FAIL("the kernel's arguments are too long");
    return 0;
}

bool old_machine;
uint64_t old_readonly[2];

bool old_kernel(const char *file) {
    static const char part[] = "com.apple.driver.AppleT8027";
    uint8_t *head = malloc(1 << 16);
    int fd = open(file, O_RDONLY);
    ssize_t n = fd < 0 || !head ? 0 : read(fd, head, 1 << 16);
    if (fd >= 0) close(fd);
    bool is = n > 32 && rd32(head) == 0xfeedfacf && rd32(head + 12) == MH_FILESET && memmem(head, (size_t)n, part, sizeof part);
    free(head);
    return is;
}

int old_boot_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out) { return old_place(m, in, ram, out, old_readonly); }

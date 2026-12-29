/* Rosetta's reading of the flag PF, made right, see numbers_compared in loader.c. compared.sh makes compared.h of this: page_checked takes the place of the kernel's check of a signed page, appended
 * goes before the function of Rosetta's two translators that writes each instruction (guest/rosetta.c). */
#include <stdint.h>

enum { WORDS = 4096, FAR = 40, READ = 0xd53b4200 /* mrs xN, nzcv */, PF = 0x531a6800 /* ubfx wD, wN, #26, #1 */, PF_SIGNED = 0x131a6800 /* sbfx */, PF_LONG = 0x935a6800 /* sbfx xD */, AF = 0x531b6c00 /* the same, #27 */, COMPARED = 0xd500405f /* axflag */,
       TURNED = 0xd500401f /* cfinv */, NOP = 0xd503201f };

/* W[I] fetches PF. The place before it in W that was changed first, or I if none was. */
static inline __attribute__((always_inline)) uint64_t corrected(uint32_t *w, uint64_t i) {
    uint32_t n = w[i] >> 5 & 31, d = w[i] & 31, wide = (w[i] & 0xfffffc00) == PF_LONG;
    uint64_t at = i - 1;
    if (!i) return i;
    if (w[at] != (READ | n)) {
        if (i < 3 || w[i - 3] != (READ | n) || (w[i - 2] & 0xfffffc00) != AF) return i;
        at = i - 3;
    }
    uint64_t k = at;
    while (k && at - k < FAR && w[k - 1] != COMPARED && (w[k - 1] & 0x7c000000) != 0x14000000 /* b, bl */ && (w[k - 1] & 0xfe000000) != 0xd6000000 /* br, blr, ret */) k--;
    if (k && w[k - 1] == COMPARED) {
        w[at] = (wide ? 0xda9f13e0 /* csetm xD */ : 0x1a9f17e0 /* cset wD */) | d; /* eq */
        w[at + 1] = (wide ? 0x9a9f3000 : 0x1a9f3000) | d << 5 | d;                /* csel D, D, zr, lo */
        if (at + 3 == i) w[i - 1] = w[i] = NOP; /* AF is 0 then */
        return at;
    }
    return i;
}

__attribute__((section("__TEXT,__page"), used)) int page_checked(void *blobs, void *pager, uint64_t offset, uint32_t *w, uint64_t *done, int *wrong) {
    *done = 4 * WORDS;
    *wrong = 0;
    for (uint64_t i = 0; i < WORDS; i++) {
        if ((w[i] & 0xfffffc00) != PF && (w[i] & 0xfffffc00) != PF_LONG) continue;
        uint64_t from = corrected(w, i);
#ifdef __aarch64__
        if (from != i) __asm__ volatile("dc cvau, %0\n dc cvau, %1\n dsb ish\n ic ivau, %0\n ic ivau, %1\n dsb ish\n isb" :: "r"(&w[from]), "r"(&w[i]));
#else
        (void)from;
#endif
    }
    return 1;
}

typedef struct { uint32_t *words; uint64_t size, room; } translation;

/* The translators' own function, with its first instruction and the way to its second put into the two empty words by guest/rosetta.c. */
#ifdef TEST_COMPARED
static void append(translation *t, uint32_t word) { t->words[t->size / 4] = word, t->size += 4; }
#else
__attribute__((section("__TEXT,__append"), used, naked)) void append(translation *t, uint32_t word) { __asm__ volatile(".word 0\n .word 0"); }
#endif

/* The register with the result that the flags at W[AT] stand for, or 31 if it isn't known any more. One that nobody keeps is written to N instead, if nothing between the two uses N. From the
 * end to the beginning: WRITTEN are the registers written until there, USED those that show up in any way, NEEDED those read before they are written again. Fields with numbers count as
 * registers too, which only makes it give up more often. */
static inline __attribute__((always_inline)) uint32_t result(uint32_t *w, uint64_t at, uint32_t n) {
    uint32_t written = 0, used = 0, needed = 0, whole = 31, part = 31, since = 0;
    uint64_t sized = 0;
    for (uint64_t k = at; k && at - k < FAR; k--) {
        uint32_t c = w[k - 1], to = c & 31, from = c >> 5 & 31, of = 1u << to, read = 1u << from | 1u << (c >> 10 & 31) | 1u << (c >> 16 & 31);
        if (c == TURNED || c == NOP || (c & 0xffe07c10) == 0xba000400 /* rmif */) continue;
        if ((c & 0xffffbc1f) == 0x3a00080d /* setf8, setf16 */) {
            sized = k;
            continue;
        }
        if ((c & 0x3f000000) == 0x31000000 /* adds, subs with a number */ || (c & 0x3f000000) == 0x2b000000 /* with a register */ || (c & 0x7f000000) == 0x6a000000 || (c & 0x7f800000) == 0x72000000 /* ands */ ||
            (c & 0x3fe0fc00) == 0x3a000000 /* adcs, sbcs */) {
            if (to != 31 && !(written & of)) return to;
            if (to != 31 && to == part && !(since & of)) return whole;
            if (to == 31 && (c & 0x7f000000) == 0x6a000000 && !(c >> 10 & 63) && from == (c >> 16 & 31) && !(written & 1u << from)) return from; /* tst wN, wN */
            uint32_t also = k > 2 ? w[k - 2] : 0, m = from;
            if (to == 31 && k > 2 && (also & 0xffffdc1f) == (0x13001c00 | m)) m = also >> 5 & 31, also = w[k - 3]; /* sxtb or sxth wM, wOTHER */
            if (to == 31 && (also & 0xffffdfe0) == (0xb3401c00 | m << 5) && !(written & 1u << (also & 31))) return also & 31; /* bfxil xKEPT, xM before the test of M's lowest part */
            if (used & 1u << n || to < 16 /* a register of the Intel program */ || (to != 31 && needed & of)) return 31;
            w[k - 1] = (c & ~31u) | n;
            if (sized && to != 31 && (w[sized - 1] >> 5 & 31) == to) w[sized - 1] = (w[sized - 1] & ~(31u << 5)) | n << 5;
            return n;
        }
        if (c == COMPARED || (c & 0x7c000000) == 0x14000000 || (c & 0x7c000000) == 0x34000000 || (c & 0xfc000000) == 0x54000000 || (c & 0xfe000000) == 0xd6000000 /* jumps */ || (c & 0xffffffe0) == (READ & ~(1u << 21)) /* msr nzcv */ ||
            (c & 0x3f000000) == 0x3a000000 /* ccmp */ || (c & 0xff203c00) == 0x1e202000 || (c & 0xff200c00) == 0x1e200400 /* fcmp, fccmp */) return 31;
        if ((c & 0xffffdc00) == 0xb3401c00 /* bfxil xTO, xFROM, #0, #8 or #16 */) {
            if (!(written & of)) whole = to, part = from, since = 0;
            needed |= 1u << from | of;
            written |= of;
            since |= of;
            used |= of | 1u << from;
            continue;
        }
        if ((c & 0x0a000000) == 0x08000000 /* to or from memory */) written |= of | read, since |= of | read, needed |= of | read;
        else written |= of, since |= of, needed = ((c & 0x7f800000) == 0x33000000 /* bfi */ ? needed | of : needed & ~of) | read;
        used |= of | read;
    }
    return 31;
}

/* Here there is room for three instructions more. PF says if the lowest byte of a result has an even number of ones. Where the result can't be had, "can't be compared" is Z and not C, and
 * all that sets Z without a comparison sets PF too, so the bit gets that. */
__attribute__((section("__TEXT,__append"), used)) void appended(translation *t, uint32_t word) {
    uint32_t pf = word & 0xfffffc00, d = word & 31, n = word >> 5 & 31;
    if (pf == PF || pf == PF_SIGNED || pf == PF_LONG) {
        uint64_t end = t->size / 4, at = end;
        if (end && t->words[end - 1] == (READ | n)) at = end - 1;
        else if (end >= 3 && t->words[end - 3] == (READ | n) && (t->words[end - 2] & 0xffffffe0) == (AF | n << 5)) at = end - 3;
        if (at != end) {
            uint32_t r = result(t->words, at, n);
            if (r != 31) {
                t->words[at] = 0x4a401000 | r << 16 | r << 5 | n;              /* eor wN, wR, wR, lsr #4 */
                if (at + 3 == end) t->words[at + 1] = 0x52800000 | (t->words[at + 1] & 31); /* AF is 0 in a VM */
                append(t, 0x4a400800 | n << 16 | n << 5 | d);                  /* eor wD, wN, wN, lsr #2 */
                append(t, 0x4a400400 | d << 16 | d << 5 | d);                  /* eor wD, wD, wD, lsr #1 */
                append(t, 0x52000000 | d << 5 | d);                            /* eor wD, wD, #1 */
            } else {
                append(t, 0x13806800 | n << 16 | n << 5 | d);                  /* ror wD, wN, #26: PF is bit 0 now, C bit 3, Z bit 4 */
                append(t, 0x0a200400 | d << 16 | d << 5 | d);                  /* bic wD, wD, wD, lsl #1 */
                append(t, 0x2a401000 | d << 16 | d << 5 | d);                  /* orr wD, wD, wD, lsr #4 */
            }
            word = (pf & 0xffc00000) | d << 5 | d; /* the same with bit 0 */
        }
    }
    append(t, word);
}

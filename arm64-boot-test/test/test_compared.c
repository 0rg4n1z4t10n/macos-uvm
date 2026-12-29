/* What src/compared.c makes of the ways in which Rosetta reads the flag PF. The answers themselves are checked by rig/x86/parity.c, under Rosetta. */
#define TEST_COMPARED
#include "../src/compared.c"
#include <assert.h>
#include <stdio.h>
#include <string.h>

enum { FCMP = 0x1e612000 /* fcmp d0, d1 */, CSET_CC = 0x1a9f27f7 /* cset w23, cc */, LONG = 9 };

static void is(const char *what, const uint32_t *in, size_t n, uint32_t next, const uint32_t *out, size_t m) {
    uint32_t w[32] = {0};
    translation t = {w, 4 * n, sizeof w};
    memcpy(w, in, 4 * n);
    appended(&t, next);
    for (size_t i = 0; i < m; i++) if (w[i] != out[i]) printf("%s: word %zu is %08x, not %08x\n", what, i, w[i], out[i]);
    assert(t.size == 4 * m && !memcmp(w, out, 4 * m));
}
#define IS(what, next, ...) is(what, in, sizeof in / 4, next, (const uint32_t[]){__VA_ARGS__}, sizeof((const uint32_t[]){__VA_ARGS__}) / 4)
#define BY_FLAGS(n, d) 0x13806800 | n << 16 | n << 5 | d, 0x0a200400 | d << 16 | d << 5 | d, 0x2a401000 | d << 16 | d << 5 | d, 0x53000000 | d << 5 | d
#define BY_RESULT(n, d) 0x4a400800 | n << 16 | n << 5 | d, 0x4a400400 | d << 16 | d << 5 | d, 0x52000000 | d << 5 | d, 0x53000000 | d << 5 | d

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    { const uint32_t in[] = {READ | 22}; IS("a signal between the two", PF | 22 << 5 | 22, READ | 22, BY_FLAGS(22, 22)); }
    { const uint32_t in[] = {FCMP, COMPARED, READ | 22}; IS("a comparison", PF | 22 << 5 | 22, FCMP, COMPARED, READ | 22, BY_FLAGS(22, 22)); }
    { const uint32_t in[] = {0x6b0600e7, READ | 22}; IS("subs w7, w7, w6", PF | 22 << 5 | 22, 0x6b0600e7, 0x4a471000 | 7 << 5 | 22, BY_RESULT(22, 22)); }
    { const uint32_t in[] = {0x6b0600ff, READ | 22}; IS("cmp w7, w6", PF | 22 << 5 | 22, 0x6b0600f6, 0x4a561000 | 22 << 5 | 22, BY_RESULT(22, 22)); }
    { const uint32_t in[] = {0x6b0600ff, 0x2a1603e1, READ | 22}; IS("w22 in use", PF | 22 << 5 | 22, 0x6b0600ff, 0x2a1603e1, READ | 22, BY_FLAGS(22, 22)); }
    { const uint32_t in[] = {0x6b0600e7, 0x52800007, READ | 22}; IS("the result is gone", PF | 22 << 5 | 22, 0x6b0600e7, 0x52800007, READ | 22, BY_FLAGS(22, 22)); }
    { const uint32_t in[] = {0x6b0600e7, 0x54000040, READ | 22}; IS("a jump between the two", PF | 22 << 5 | 22, 0x6b0600e7, 0x54000040, READ | 22, BY_FLAGS(22, 22)); }
    { const uint32_t in[] = {0x6b2682f6, 0xb3401ec7, 0x3a000acd, 0x52800056, CSET_CC, READ | 24, AF | 24 << 5 | 23, 0x331c02f6}; /* subs w22, w23, w6, sxtb; bfxil x7, x22, #0, #8; setf8 w22; mov w22, #2 */
      IS("pushf", PF | 24 << 5 | 23, 0x6b2682f6, 0xb3401ec7, 0x3a000acd, 0x52800056, CSET_CC, 0x4a471000 | 7 << 5 | 24, 0x52800017, 0x331c02f6, BY_RESULT(24, 23)); }
    { const uint32_t in[] = {0x6b2682f6, 0x3a000acd, 0x52800056, CSET_CC, READ | 24, AF | 24 << 5 | 23, 0x331c02f6}; /* without the copy */
      IS("cmp, pushf", PF | 24 << 5 | 23, 0x6b2682f8, 0x3a000b0d, 0x52800056, CSET_CC, 0x4a581000 | 24 << 5 | 24, 0x52800017, 0x331c02f6, BY_RESULT(24, 23)); }
    { const uint32_t in[] = {0xb3401ee7, 0x13001ef9, 0x6a19033f, 0x2a3803f9, READ | 24}; /* bfxil x7, x23, #0, #8; sxtb w25, w23; tst w25, w25; mvn w25, w24 */
      IS("shl", PF | 24 << 5 | 23, 0xb3401ee7, 0x13001ef9, 0x6a19033f, 0x2a3803f9, 0x4a471000 | 7 << 5 | 24, BY_RESULT(24, 23)); }
    { const uint32_t in[] = {FCMP}; IS("another instruction", READ | 22, FCMP, READ | 22); }
    { const uint32_t in[] = {FCMP}; IS("bit 26 of something else", PF | 22 << 5 | 22, FCMP, PF | 22 << 5 | 22); }

    static uint32_t page[WORDS] = {0x14000000, FCMP, COMPARED, READ | 22, PF | 22 << 5 | 23, FCMP, COMPARED, READ | 22, PF_LONG | 22 << 5 | 22, FCMP, COMPARED, READ | 24, AF | 24 << 5 | 23, 0x331c02f6, PF | 24 << 5 | 23, 0x6b0600e7, READ | 22, PF | 22 << 5 | 22};
    static const uint32_t now[] = {0x14000000, FCMP, COMPARED, 0x1a9f17f7, 0x1a9f32f7, FCMP, COMPARED, 0xda9f13f6, 0x9a9f32d6, FCMP, COMPARED, 0x1a9f17f7, 0x1a9f32f7, NOP, NOP, 0x6b0600e7, 0x1a9f17f6, 0x1a9f32d6}; /* after whole numbers it sets PF for zero alone, which is right */
    uint64_t done = 0;
    int wrong = 1;
    assert(page_checked(0, 0, 0, page, &done, &wrong) == 1 && done == sizeof page && !wrong);
    for (size_t i = 0; i < sizeof now / 4; i++) if (page[i] != now[i]) printf("page: word %zu is %08x, not %08x\n", i, page[i], now[i]);
    assert(!memcmp(page, now, sizeof now));
    printf("ok\n");
}

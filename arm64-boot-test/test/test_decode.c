#include "../src/decode.h"
#include <assert.h>
#include <stdio.h>

/* Encodings from LLVM's assembler. */
static const struct { const char *text; uint32_t in; access_t want; } cases[] = {
    {"str w9, [x8, #128]!", 0xb8080d09, {.load = 0, .simd = 0, .writeback = 1, .sign = 0, .wide = 1, .size = 4, .count = 1, .rt = {9, 0}, .rn = 8, .offset = 128}},
    {"ldr x3, [x4], #-8", 0xf85f8483, {.load = 1, .simd = 0, .writeback = 1, .sign = 0, .wide = 1, .size = 8, .count = 1, .rt = {3, 0}, .rn = 4, .offset = -8}},
    {"stp x1, x2, [x3]", 0xa9000861, {.load = 0, .simd = 0, .writeback = 0, .sign = 0, .wide = 1, .size = 8, .count = 2, .rt = {1, 2}, .rn = 3, .offset = 0}},
    {"ldp w5, w6, [x7, #-8]!", 0x29ff18e5, {.load = 1, .simd = 0, .writeback = 1, .sign = 0, .wide = 1, .size = 4, .count = 2, .rt = {5, 6}, .rn = 7, .offset = -8}},
    {"stp q0, q1, [x9], #32", 0xac810520, {.load = 0, .simd = 1, .writeback = 1, .sign = 0, .wide = 1, .size = 16, .count = 2, .rt = {0, 1}, .rn = 9, .offset = 32}},
    {"ldpsw x10, x11, [x12]", 0x69402d8a, {.load = 1, .simd = 0, .writeback = 0, .sign = 1, .wide = 1, .size = 4, .count = 2, .rt = {10, 11}, .rn = 12, .offset = 0}},
    {"str q7, [x2]", 0x3d800047, {.load = 0, .simd = 1, .writeback = 0, .sign = 0, .wide = 1, .size = 16, .count = 1, .rt = {7, 0}, .rn = 2, .offset = 0}},
    {"ldrsb w1, [x2], #1", 0x38c01441, {.load = 1, .simd = 0, .writeback = 1, .sign = 1, .wide = 0, .size = 1, .count = 1, .rt = {1, 0}, .rn = 2, .offset = 1}},
    {"ldrsw x1, [x2, #4]!", 0xb8804c41, {.load = 1, .simd = 0, .writeback = 1, .sign = 1, .wide = 1, .size = 4, .count = 1, .rt = {1, 0}, .rn = 2, .offset = 4}},
    {"strb wzr, [sp, #-16]!", 0x381f0fff, {.load = 0, .simd = 0, .writeback = 1, .sign = 0, .wide = 1, .size = 1, .count = 1, .rt = {31, 0}, .rn = 31, .offset = -16}},
    {"ldr d3, [x6], #8", 0xfc4084c3, {.load = 1, .simd = 1, .writeback = 1, .sign = 0, .wide = 1, .size = 8, .count = 1, .rt = {3, 0}, .rn = 6, .offset = 8}},
};

int main(void) {
    for (unsigned i = 0; i < sizeof cases / sizeof *cases; i++) {
        access_t a;
        const access_t *w = &cases[i].want;
        bool ok = decode_access(cases[i].in, &a) && a.load == w->load && a.simd == w->simd && a.writeback == w->writeback &&
                  a.sign == w->sign && a.wide == w->wide && a.size == w->size && a.count == w->count && a.rt[0] == w->rt[0] &&
                  (a.count == 1 || a.rt[1] == w->rt[1]) && a.rn == w->rn && (!a.writeback || a.offset == w->offset);
        if (!ok) return printf("wrong: %s\n", cases[i].text), 1;
    }
    access_t a;
    assert(!decode_access(0xd503201f, &a) && !decode_access(0x8b020020, &a) && !decode_access(0xd65f03c0, &a));
    puts("decoder tests passed");
    return 0;
}

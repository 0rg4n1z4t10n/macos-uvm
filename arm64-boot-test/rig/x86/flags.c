/* What an Intel processor's flags and small numbers are after an instruction, against what they have to be: PF, AF, CF, OF, SF, ZF after add and sub in all sizes, and MXCSR's ways. */
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <xmmintrin.h>

/* Without the flag PF, which the compiler itself would use. */
static __attribute__((noinline)) int even(uint8_t v) { v ^= v >> 4; return 0x9669 >> (v & 15) & 1; }

static uint64_t rnd(void) { static uint64_t s = 88172645463325252ull; s ^= s << 13, s ^= s >> 7, s ^= s << 17; return s; }
#define ONE(T, R, bits) \
    static int one_##bits(uint64_t x, uint64_t y, int sub) { \
        T a = (T)x, b = (T)y, r = (T)(sub ? a - b : a + b); uint64_t f; T got = a; \
        if (sub) __asm__ volatile("sub %2, %0; pushfq; popq %1" : "+" R(got), "=r"(f) : R(b) : "cc"); \
        else __asm__ volatile("add %2, %0; pushfq; popq %1" : "+" R(got), "=r"(f) : R(b) : "cc"); \
        int top = bits - 1; \
        uint64_t want = (sub ? a < b : r < a) | (uint64_t)even((uint8_t)r) << 2 | (uint64_t)(((a ^ b ^ r) >> 4) & 1) << 4 | (uint64_t)(r == 0) << 6 | (uint64_t)((r >> top) & 1) << 7 | \
            (uint64_t)(((sub ? (a ^ b) & (a ^ r) : ~(a ^ b) & (a ^ r)) >> top) & 1) << 11; \
        return got != r ? 0x10000 : (int)((f ^ want) & 0x8d5); \
    }
ONE(uint8_t, "q", 8) ONE(uint16_t, "r", 16) ONE(uint32_t, "r", 32) ONE(uint64_t, "r", 64)

static double ms(void) { static mach_timebase_info_data_t t; if (!t.denom) mach_timebase_info(&t); return (double)mach_absolute_time() * t.numer / t.denom / 1e6; }

int main(void) {
    int (*all[])(uint64_t, uint64_t, int) = {one_8, one_16, one_32, one_64}; long bad[4][17] = {{0}};
    for (int i = 0; i < 400000; i++) { uint64_t x = rnd() >> (rnd() & 63), y = rnd() >> (rnd() & 63); int d = all[i & 3](x, y, i >> 2 & 1); for (int b = 0; b < 17; b++) bad[i & 3][b] += d >> b & 1; }
    for (int s = 0; s < 4; s++) printf("%d bits: wrong CF %ld PF %ld AF %ld ZF %ld SF %ld OF %ld result %ld of 100000\n", 8 << s, bad[s][0], bad[s][2], bad[s][4], bad[s][6], bad[s][7], bad[s][11], bad[s][16]);
    volatile float tiny = 1e-39f, one = 1, zero = 0; union { float f; uint32_t u; } n = {.f = zero / zero}, k; unsigned was = _mm_getcsr();
    k.f = tiny * one; printf("0/0 is %08x (Intel: ffc00000), a small number %08x (kept: 000ae398)\n", n.u, k.u);
    _mm_setcsr(was | 0x8040); k.f = tiny * one; _mm_setcsr(was); printf("with FTZ and DAZ %08x (0)\n", k.u);
    __m128 q = _mm_set_ss(n.f), m = _mm_set_ss(3), a = _mm_min_ss(q, m), b = _mm_min_ss(m, q); printf("min(NaN, 3) %g, min(3, NaN) %g (Intel: 3, nan)\n", _mm_cvtss_f32(a), _mm_cvtss_f32(b));
    double t = ms(); uint32_t v = 1; for (int i = 0; i < 100000000; i++) __asm__ volatile("add $7, %0" : "+r"(v)::"cc"); double t1 = ms(); uint64_t p = 0;
    for (int i = 0; i < 100000000; i++) { uint8_t z; __asm__ volatile("add $7, %0; setp %1" : "+r"(v), "=q"(z)::"cc"); p += z; } double t2 = ms();
    for (int i = 0; i < 100000000; i++) { __asm__ volatile("add $7, %0; lahf; movzbl %%ah, %%eax; add %%rax, %1" : "+r"(v), "+r"(p)::"cc", "rax"); }
    printf("a hundred million adds %.0f ms, with PF read %.0f ms, with all flags read %.0f ms (%llu)\n", t1 - t, t2 - t1, ms() - t2, (unsigned long long)p);
}

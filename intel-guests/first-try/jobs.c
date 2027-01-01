/* The same small jobs natively, under Rosetta and in the engine, one line a job: name, time per unit in ns.
 * -DFLAT makes the image without a system that the engine runs: only write, exit, mmap and the clock are asked for. */
#include <stdatomic.h>
#include <stdint.h>
#ifdef FLAT
#include "flatlibc.h"
#else
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/time.h>
#endif

#define SLICE 200e6
#define COUNT(a) ((int)(sizeof(a) / sizeof *(a)))
#define noinline __attribute__((noinline))

static volatile uint64_t sink;
static uint32_t *chain;
static unsigned char *text, *other;
enum { CHAIN = 1 << 22, TEXT = 1 << 20 };

static double now(void) {
    struct timeval t;
    gettimeofday(&t, 0);
    return (double)t.tv_sec * 1e9 + t.tv_usec * 1e3;
}

static void *room(unsigned long size, int also) {
    void *p = mmap(0, size, PROT_READ | PROT_WRITE | also, MAP_PRIVATE | MAP_ANON, -1, 0);
    return p == MAP_FAILED ? 0 : p;
}

static uint32_t rol(uint32_t x, int n) { return x << n | x >> (32 - n); }

static void hash(long n) {
    uint32_t a = 1, b = 2, c = 3, d = 4;
    for (long i = 0; i < n; i++) {
        a += b; d = rol(d ^ a, 16);
        c += d; b = rol(b ^ c, 12);
        a += b; d = rol(d ^ a, 8);
        c += d; b = rol(b ^ c, 7);
    }
    sink = a ^ b ^ c ^ d;
}

static void load_random(long n) {
    uint32_t at = 0;
    for (long i = 0; i < n; i++) at = chain[at];
    sink = at;
}

static void bytes(long n) {
    uint32_t h = 0;
    for (long i = 0; i < n; i++) {
        unsigned char c = text[i & (TEXT - 1)];
        other[h & (TEXT - 1)] = c;
        h = h * 31 + c;
    }
    sink = h;
}

static void copying(long n) {
    typedef uint64_t v2 __attribute__((vector_size(16)));
    for (long i = 0; i < n; i++)
        for (int k = 0; k < 65536; k += 16) {
            v2 v = *(volatile v2 *)(text + k);
            *(volatile v2 *)(other + k) = v;
        }
    sink = other[n & 65535];
}

static noinline uint64_t fib(int n) { return n < 2 ? (uint64_t)n : fib(n - 1) + fib(n - 2); }
static void calls(long n) {
    for (long i = 0; i < n; i++) {
        int k = 20;
        __asm__ volatile("" : "+r"(k));
        sink = fib(k);
    }
}

static noinline uint64_t f0(uint64_t x) { return x + 1; }
static noinline uint64_t f1(uint64_t x) { return x ^ 5; }
static noinline uint64_t f2(uint64_t x) { return x * 3; }
static noinline uint64_t f3(uint64_t x) { return x >> 1; }

static void jumps(long n) {
    uint64_t (*volatile table[4])(uint64_t) = {f0, f1, f2, f3};
    uint64_t x = 1;
    for (long i = 0; i < n; i++) x = table[(x ^ (uint64_t)i) & 3](x);
    sink = x;
}

static void doubles(long n) {
    double x = 1, y = 0, z = 0.5;
    for (long i = 0; i < n; i++) {
        double r = 1 / (1 + x * x + y * y);
        x += 0.01 * (y - z) * r; y += 0.01 * (z - x) * r; z += 0.01 * (x - y) * r;
    }
    sink = (uint64_t)(x * 1e6 + y + z);
}

static void vectors(long n) {
    typedef float v4 __attribute__((vector_size(16)));
    v4 a = {1, 2, 3, 4}, b = {0.5f, 0.25f, 0.125f, 1}, c = {0, 0, 0, 0};
    for (long i = 0; i < n; i++) {
        c = c * b + a;
        __asm__ volatile("" : : : "memory");
    }
    sink = (uint64_t)(c[0] + c[1] + c[2]);
}

static void atomics(long n) {
    static _Atomic uint64_t x;
    for (long i = 0; i < n; i++) atomic_fetch_add(&x, 1);
    sink = x;
}

static const struct { const char *name; void (*run)(long); double units; } jobs[] = {
    {"integer round", hash, 1},  {"random load, 16 MB", load_random, 1}, {"byte loop with stores", bytes, 1},
    {"copy, per KB", copying, 64}, {"function call", calls, 21891},      {"indirect call", jumps, 1},
    {"double precision step", doubles, 1}, {"vector step", vectors, 1},  {"atomic add", atomics, 1},
};

#ifdef __x86_64__
/* Code that no translator has seen: 4,096 functions of 64 instructions with other numbers in each. */
static void new_code(void) {
    enum { FUNCTIONS = 4096, STEPS = 21 };
    unsigned char *code = room(FUNCTIONS * 512, PROT_EXEC), *p = code;
    if (!code) return (void)printf("JOB new code: no memory that can be run\n");
    uint32_t seed = 1;
    for (int f = 0; f < FUNCTIONS; f++) {
        p = code + f * 512;
        for (int i = 0; i < STEPS; i++) {
            seed = seed * 1664525u + 1013904223u;
            *p++ = 0x48, *p++ = 0x05, *(uint32_t *)p = seed >> 1, p += 4; /* add rax, number */
            *p++ = 0x48, *p++ = 0x31, *p++ = 0xc7;                         /* xor rdi, rax */
            *p++ = 0x48, *p++ = 0xc1, *p++ = 0xc0, *p++ = seed >> 27 | 1;  /* rol rax, number */
        }
        *p++ = 0xc3;
    }
    double times[3];
    for (int t = 0; t < COUNT(times); t++) {
        double start = now();
        uint64_t x = 0;
        for (int f = 0; f < FUNCTIONS; f++) x += ((uint64_t (*)(uint64_t))(code + f * 512))(x);
        sink = x;
        times[t] = now() - start;
    }
    printf("JOB new code, an instruction, first run = %.2f ns\n", times[0] / (FUNCTIONS * (STEPS * 3 + 1)));
    printf("JOB new code, an instruction, third run = %.2f ns\n", times[2] / (FUNCTIONS * (STEPS * 3 + 1)));
}
#endif

static int all(void) {
    chain = room(CHAIN * sizeof *chain, 0), text = room(TEXT, 0), other = room(TEXT, 0);
    if (!chain || !text || !other) return 1;
    uint32_t at = 0;
    for (uint32_t i = 0; i < CHAIN; i++) {
        uint32_t next = (at * 1664525u + 1013904223u) & (CHAIN - 1);
        chain[at] = next, at = next;
    }
    for (int i = 0; i < TEXT; i++) text[i] = (unsigned char)(i * 7 ^ i >> 3);
    for (int j = 0; j < COUNT(jobs); j++) {
        long n = 64;
        double took, best = 0;
        for (;;) {
            double start = now();
            jobs[j].run(n);
            took = now() - start;
            if (took >= SLICE / 2) break;
            n = took < SLICE / 40 ? n * 10 : (long)((double)n * SLICE / took) + 1;
        }
        for (int again = 0; again < 3; again++) {
            double start = now();
            jobs[j].run(n);
            took = now() - start;
            if (!again || took < best) best = took;
        }
        printf("JOB %s = %.3f ns\n", jobs[j].name, best / ((double)n * jobs[j].units));
    }
#ifdef __x86_64__
    new_code();
#endif
    printf("JOB end\n");
    return 0;
}

#ifdef FLAT
int flat_main(unsigned long a, unsigned long b) { (void)a, (void)b; return all(); }
#else
int main(void) { setvbuf(stdout, 0, _IOLBF, 0); return all(); }
#endif

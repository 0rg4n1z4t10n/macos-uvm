/* What an Intel program needs of Rosetta: libraries, threads that see memory in Intel's order, signals, code made at run time, and speed. The same source runs natively. */
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <sys/ucontext.h>
#include <unistd.h>

#define ROUNDS 2000000
static struct { _Alignas(128) _Atomic int v; } x, y, turn, done[2];
static int a, b;
static void *left(void *u) {
    for (int i = 1; i <= ROUNDS; i++) {
        while (atomic_load(&turn.v) != i) {}
        atomic_store_explicit(&x.v, i, memory_order_relaxed);
        atomic_signal_fence(memory_order_seq_cst);
        atomic_store_explicit(&y.v, i, memory_order_relaxed);
        atomic_store(&done[0].v, i);
    }
    return u;
}
static void *right(void *u) {
    for (int i = 1; i <= ROUNDS; i++) {
        while (atomic_load(&turn.v) != i) {}
        b = atomic_load_explicit(&y.v, memory_order_relaxed);
        atomic_signal_fence(memory_order_seq_cst);
        a = atomic_load_explicit(&x.v, memory_order_relaxed);
        atomic_store(&done[1].v, i);
    }
    return u;
}
/* A writer that stores x, then y. A reader that sees the new y has to see the new x on Intel, not on ARM. */
static long out_of_order(void) {
    pthread_t t[2];
    long bad = 0;
    pthread_create(&t[0], NULL, left, NULL), pthread_create(&t[1], NULL, right, NULL);
    for (int i = 1; i <= ROUNDS; i++) {
        atomic_store(&turn.v, i);
        while (atomic_load(&done[0].v) != i || atomic_load(&done[1].v) != i) {}
        bad += b == i && a != i;
    }
    pthread_join(t[0], NULL), pthread_join(t[1], NULL);
    return bad;
}

static volatile sig_atomic_t caught;
static void on_signal(int n, siginfo_t *i, void *c) {
    ucontext_t *u = c;
    caught = n;
#ifdef __x86_64__
    u->uc_mcontext->__ss.__rip += 2; /* past ud2 */
#else
    u->uc_mcontext->__ss.__pc += 4;
#endif
    (void)i;
}

static int made_code(void) {
#ifdef __x86_64__
    static const uint8_t code[] = {0x8d, 0x04, 0x37, 0xc3}; /* lea eax, [rdi + rsi]; ret */
    uint8_t *p = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_JIT, -1, 0);
    if (p == MAP_FAILED) return -1;
    memcpy(p, code, sizeof code);
    int first = ((int (*)(int, int))p)(40, 2);
    p[1] = 0x44, p[2] = 0x37, p[3] = 1, p[4] = 0xc3; /* one more, over the old code */
    return first * 1000 + ((int (*)(int, int))p)(40, 2);
#else
    return 42043;
#endif
}

static double ms(void) {
    static mach_timebase_info_data_t t;
    if (!t.denom) mach_timebase_info(&t);
    return (double)mach_absolute_time() * t.numer / t.denom / 1e6;
}

int main(int argc, char **argv) {
    int translated = -1;
    size_t n = sizeof translated;
    sysctlbyname("sysctl.proc_translated", &translated, &n, NULL, 0);
    printf("%s, translated %d\n", sizeof(void *) == 8 &&
#ifdef __x86_64__
           1 ? "Intel" : "",
#else
           1 ? "ARM" : "",
#endif
           translated);
    struct sigaction s = {.sa_sigaction = on_signal, .sa_flags = SA_SIGINFO};
    sigaction(SIGILL, &s, NULL);
#ifdef __x86_64__
    __asm__ volatile("ud2");
#else
    __asm__ volatile("udf #0");
#endif
    printf("signal %d, code made at run time %d\n", (int)caught, made_code());
    double t0 = ms();
    uint64_t h = 1469598103934665603ull;
    for (long i = 0; i < 300000000; i++) h = (h ^ (uint64_t)i) * 1099511628211ull;
    double t1 = ms(), f = 0;
    for (long i = 1; i < 30000000; i++) f += sqrt((double)i) / (double)(i + 1);
    double t2 = ms();
    char *m = malloc(64 << 20), *o = malloc(64 << 20);
    for (int i = 0; i < 20; i++) memset(m, i, 64 << 20), memcpy(o, m, 64 << 20);
    double t3 = ms();
    printf("whole numbers %.0f ms, floating point %.0f ms, memory %.0f ms (%llx %.3f %d)\n", t1 - t0, t2 - t1, t3 - t2, (unsigned long long)h, f, o[99]);
    printf("out of Intel's order: %ld of %d\n", out_of_order(), ROUNDS);
    return argc > 1 ? atoi(argv[1]) : 0;
}

/* The flag PF after every kind of instruction that sets it, read in each way a program can, against what an Intel
   processor gives. Under Rosetta. With a name as its argument it also keeps its own translation as NAME.0 and so on. */
#include <libproc.h>
#include <mach/mach.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
extern kern_return_t mach_vm_region(vm_map_read_t, mach_vm_address_t *, mach_vm_size_t *, vm_region_flavor_t, vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);

#define SETP "setp %b1\n"
#define JP "movl $1, %k1\n jp 7f\n xorl %k1, %k1\n 7:\n"
#define CMOVP "movl $0, %k1\n movl $1, %%ecx\n cmovpl %%ecx, %k1\n"
#define PUSHF "pushfq\n popq %q1\n shrq $2, %q1\n"
#define LAHF "movq %%rax, %%rcx\n lahf\n movzbl %%ah, %k1\n movq %%rcx, %%rax\n shrl $2, %k1\n"
#define FAR "movl %%ecx, %%ecx\n leaq 1(%q1), %q1\n movq %q1, %%rcx\n setp %b1\n"

#define ONE(n, w, how, code) static __attribute__((noinline)) int n##w##how(uint64_t a, uint64_t b) { uint64_t p = 0; \
    __asm__ volatile(code how : "+r"(a), "+r"(p) : "r"(b) : "cc", "rcx", "rax"); return p & 1; }
#define WAYS(n, w, code) ONE(n, w, SETP, code) ONE(n, w, JP, code) ONE(n, w, CMOVP, code) ONE(n, w, PUSHF, code) ONE(n, w, LAHF, code) ONE(n, w, FAR, code) \
    static int (*const n##w[])(uint64_t, uint64_t) = {n##w##SETP, n##w##JP, n##w##CMOVP, n##w##PUSHF, n##w##LAHF, n##w##FAR};
#define ALL(n, i) WAYS(n, 8, #i "b %b2, %b0\n") WAYS(n, 16, #i "w %w2, %w0\n") WAYS(n, 32, #i "l %k2, %k0\n") WAYS(n, 64, #i "q %q2, %q0\n")
#define ALONE(n, i) WAYS(n, 8, #i "b %b0\n") WAYS(n, 16, #i "w %w0\n") WAYS(n, 32, #i "l %k0\n") WAYS(n, 64, #i "q %q0\n")
#define SHIFT(n) WAYS(n, 8, #n "b $3, %b0\n") WAYS(n, 16, #n "w $3, %w0\n") WAYS(n, 32, #n "l $3, %k0\n") WAYS(n, 64, #n "q $3, %q0\n")
ALL(add, add) ALL(sub, sub) ALL(cmp, cmp) ALL(and, and) ALL(or, or) ALL(xor, xor) ALL(test, test)
ALONE(inc, inc) ALONE(dec, dec) ALONE(neg, neg) SHIFT(shl) SHIFT(shr) SHIFT(sar)
WAYS(adc, 32, "stc\n adcl %k2, %k0\n") WAYS(sbb, 32, "stc\n sbbl %k2, %k0\n") WAYS(self, 32, "testl %k0, %k0\n") WAYS(imm, 32, "cmpl $5, %k0\n") WAYS(bit, 32, "testl $0x13, %k0\n")

static int width;
static uint64_t r_add(uint64_t a, uint64_t b) { return a + b; } static uint64_t r_sub(uint64_t a, uint64_t b) { return a - b; }
static uint64_t r_and(uint64_t a, uint64_t b) { return a & b; } static uint64_t r_or(uint64_t a, uint64_t b) { return a | b; } static uint64_t r_xor(uint64_t a, uint64_t b) { return a ^ b; }
static uint64_t r_inc(uint64_t a, uint64_t b) { return a + 1; } static uint64_t r_dec(uint64_t a, uint64_t b) { return a - 1; } static uint64_t r_neg(uint64_t a, uint64_t b) { return -a; }
static uint64_t r_shl(uint64_t a, uint64_t b) { return a << 3; } static uint64_t r_shr(uint64_t a, uint64_t b) { return width == 64 ? a >> 3 : (a & ((1ull << width) - 1)) >> 3; } static uint64_t r_sar(uint64_t a, uint64_t b) { return (uint64_t)((int64_t)(a << (64 - width)) >> (64 - width) >> 3); }
static uint64_t r_adc(uint64_t a, uint64_t b) { return a + b + 1; } static uint64_t r_sbb(uint64_t a, uint64_t b) { return a - b - 1; }
static uint64_t r_self(uint64_t a, uint64_t b) { return a; } static uint64_t r_imm(uint64_t a, uint64_t b) { return a - 5; } static uint64_t r_bit(uint64_t a, uint64_t b) { return a & 0x13; }

static const struct { const char *name; int bits; int (*const *ways)(uint64_t, uint64_t); uint64_t (*want)(uint64_t, uint64_t); } tests[] = {
#define T4(n, r) {#n, 8, n##8, r}, {#n, 16, n##16, r}, {#n, 32, n##32, r}, {#n, 64, n##64, r}
    T4(add, r_add), T4(sub, r_sub), T4(cmp, r_sub), T4(and, r_and), T4(or, r_or), T4(xor, r_xor), T4(test, r_and), T4(inc, r_inc), T4(dec, r_dec), T4(neg, r_neg), T4(shl, r_shl), T4(shr, r_shr), T4(sar, r_sar),
    {"adc", 32, adc32, r_adc}, {"sbb", 32, sbb32, r_sbb}, {"test itself", 32, self32, r_self}, {"cmp 5", 32, imm32, r_imm}, {"test 0x13", 32, bit32, r_bit},
};

/* Without PF, which the compiler itself would use. */
static __attribute__((noinline)) int even(uint64_t v) { v ^= v >> 4; return 0x9669 >> (v & 15) & 1; }

static void keep(const char *to) {
    mach_vm_address_t at = 0; mach_vm_size_t size = 0;
    for (int n = 0;; at += size) {
        vm_region_basic_info_data_64_t info; mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t none; char path[4096] = "", out[1024];
        if (mach_vm_region(mach_task_self(), &at, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &none)) return;
        proc_regionfilename(getpid(), at, path, sizeof path);
        size_t l = strlen(path);
        if (l < 4 || strcmp(path + l - 4, ".aot") || !strstr(path, "parity") || !(info.protection & VM_PROT_READ)) continue;
        snprintf(out, sizeof out, "%s.%d", to, n++);
        FILE *f = fopen(out, "wb");
        if (f) { fwrite((void *)at, 1, size, f); fclose(f); }
    }
}

int main(int argc, char **argv) {
    static const char *const ways[] = {"setp", "jp", "cmovp", "pushf", "lahf", "setp, two instructions later"};
    int bad = 0;
    for (unsigned w = 0; w < 6; w++) {
        printf("%s:", ways[w]);
        for (unsigned t = 0; t < sizeof tests / sizeof *tests; t++) {
            int wrong = 0; width = tests[t].bits; uint64_t x = 88172645463325252;
            for (int i = 0; i < 2000; i++) {
                x ^= x << 13; x ^= x >> 7; x ^= x << 17;
                uint64_t a = i & 1 ? x : x & 15, b = i & 2 ? x >> 23 : x >> 60;
                wrong += tests[t].ways[w](a, b) != even(tests[t].want(a, b));
            }
            if (wrong) printf(" %s %d: %d", tests[t].name, tests[t].bits, wrong), bad++;
        }
        printf("\n");
    }
    printf("%d of %d kinds wrong\n", bad, (int)(6 * sizeof tests / sizeof *tests));
    if (argc > 1) keep(argv[1]);
    if (argc > 1) printf("add32 setp %p jp %p pushf %p lahf %p later %p, cmp8 setp %p, and8 %p, shl32 %p, sub64 %p, test16 %p, add8 %p, sub16 %p, shr8 %p, inc8 %p, neg16 %p, imm %p, adc %p\n", add32[0], add32[1], add32[3], add32[4], add32[5], cmp8[0], and8[0], shl32[0], sub64[0], test16[0], add8[0], sub16[0], shr8[0], inc8[0], neg16[0], imm32[0], adc32[0]);
    return bad != 0;
}

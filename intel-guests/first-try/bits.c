/* Which of the bits that Rosetta gets from the processor may a VM of Hypervisor.framework set, and do they do anything there? Names of the bits: Apple's xnu, osfmk/arm64/proc_reg.h. */
#include <Hypervisor/Hypervisor.h>
#include <libkern/OSCacheControl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <unistd.h>

#define BASE 0x40000000ull
#define SIZE 0x10000
#define ACTLR ((hv_sys_reg_t)0xc081)
#define OK(call) do { \
        hv_return_t result = (call); \
        if (result) { printf("BITS stopped: %s = %#x\n", #call, (unsigned)result); exit(1); } \
    } while (0)

extern const uint8_t guest_start[], guest_flags[], guest_scratch[], guest_end[];
static uint8_t *ram;
static hv_vcpu_t cpu;
static hv_vcpu_exit_t *left;

typedef struct { const char *name; unsigned op0, op1, crn, crm, op2; } reg;
static const reg actlr = {"ACTLR_EL1", 3, 0, 1, 0, 1};
static const reg others[] = {
    {"AIDR_EL1", 3, 1, 0, 0, 7}, {"ASPSR_EL1", 3, 6, 15, 8, 3}, {"AFPCR_EL0", 3, 6, 15, 2, 5}, {"ID_AA64MMFR1_EL1", 3, 0, 0, 7, 1}, {"ID_AA64ISAR0_EL1", 3, 0, 0, 6, 0},
    {"ID_AA64ISAR1_EL1", 3, 0, 0, 6, 1}, {"FPCR", 3, 3, 4, 4, 0},
};

static uint64_t get(int r) { uint64_t v; OK(hv_vcpu_get_reg(cpu, HV_REG_X0 + (hv_reg_t)r, &v)); return v; }
static void put(int r, uint64_t v) { OK(hv_vcpu_set_reg(cpu, HV_REG_X0 + (hv_reg_t)r, v)); }
static uint64_t where(const uint8_t *p) { return BASE + (uint64_t)(p - guest_start); }

/* Runs from there to `hvc #7`, also past what the hypervisor doesn't allow. Returns the syndrome of the last such stop. */
static uint64_t run(uint64_t pc, uint64_t state) {
    uint64_t refused = 0;
    OK(hv_vcpu_set_reg(cpu, HV_REG_PC, pc));
    OK(hv_vcpu_set_reg(cpu, HV_REG_CPSR, state));
    for (int i = 0; i < 1000; i++) {
        OK(hv_vcpu_run(cpu));
        if (left->reason != HV_EXIT_REASON_EXCEPTION) { printf("BITS stopped: exit reason %u\n", (unsigned)left->reason); exit(1); }
        uint64_t s = left->exception.syndrome;
        if (s >> 26 == 0x16 && (s & 0xffff) == 7) return refused;
        if (s >> 26 != 0x18 && s >> 26 != 0) {
            OK(hv_vcpu_get_reg(cpu, HV_REG_PC, &pc));
            printf("BITS stopped: syndrome %#llx at %#llx\n", (unsigned long long)s, (unsigned long long)pc);
            exit(1);
        }
        refused = s;
        OK(hv_vcpu_get_reg(cpu, HV_REG_PC, &pc));
        OK(hv_vcpu_set_reg(cpu, HV_REG_PC, pc + 4));
    }
    printf("BITS stopped: it doesn't come to an end\n");
    exit(1);
}

/* x0 into the register if asked for, then the register into x1. */
static bool access_reg(const reg *r, const uint64_t *in, uint64_t *out, const char **why) {
    uint32_t bits = (r->op0 - 2) << 19 | r->op1 << 16 | r->crn << 12 | r->crm << 8 | r->op2 << 5;
    uint32_t code[] = {in ? 0xd5100000 | bits : 0xd503201f, 0xd5033fdf, 0xd5300000 | bits | 1, 0xd40000e2};
    uint8_t *at = ram + (guest_scratch - guest_start);
    memcpy(at, code, sizeof code);
    sys_icache_invalidate(at, sizeof code);
    sys_dcache_flush(at, sizeof code);
    if (in) put(0, *in);
    put(1, 0), put(28, 0);
    uint64_t outside = run(where(guest_scratch), 0x3c5);
    *out = get(1);
    *why = outside ? "the hypervisor stops it" : get(28) ? "undefined there" : "";
    return !outside && !get(28);
}

static uint64_t host_get(void) { uint64_t v = 0; OK(hv_vcpu_get_sys_reg(cpu, ACTLR, &v)); return v; }

static void flags(const char *when, bool aspsr, bool change, uint64_t state) {
    put(26, aspsr), put(23, change), put(20, 0), put(21, 0), put(22, 0), put(28, 0);
    uint64_t outside = run(where(guest_flags), state);
#define PA(v) (int)((v) >> 26 & 1), (int)((v) >> 27 & 1)
    printf("BITS flags %s: after 0x0f + 1 bits 26, 27 = %d %d; after 3 + 0 = %d %d; in the handler %d %d, its SPSR %d %d, ASPSR %#llx; after the exceptions %d %d and %d %d%s\n", when, PA(get(3)), PA(get(6)),
           PA(get(22)), PA(get(20)), (unsigned long long)get(21), PA(get(7)), PA(get(8)), outside ? ", stopped by the hypervisor" : get(28) ? ", something undefined" : "");
}

int main(void) {
    static const struct { const char *name; int bit; } bits[] = {{"EnTSO", 1}, {"EnAPFLG", 4}, {"EnAFP", 5}, {"EnPRSV", 6}};
    char model[64] = "", os[64] = "";
    size_t n = sizeof model, k = sizeof os;
    uint64_t v;
    const char *why;
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm(30);
    sysctlbyname("machdep.cpu.brand_string", model, &n, NULL, 0);
    sysctlbyname("kern.osproductversion", os, &k, NULL, 0);
    printf("BITS on %s, macOS %s\n", model, os);
    ram = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    memcpy(ram, guest_start, (size_t)(guest_end - guest_start));
    sys_icache_invalidate(ram, SIZE);
    sys_dcache_flush(ram, SIZE);
    OK(hv_vm_create(NULL));
    OK(hv_vm_map(ram, BASE, SIZE, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    OK(hv_vcpu_create(&cpu, &left, NULL));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_VBAR_EL1, BASE));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_CPACR_EL1, 3 << 20));

    hv_return_t readable = hv_vcpu_get_sys_reg(cpu, ACTLR, &v);
    if (readable) return printf("BITS stopped: ACTLR_EL1 can't be read, %#x\n", (unsigned)readable), 1;
    uint64_t before = v;
    printf("BITS ACTLR_EL1 as the VM starts = %#llx\n", (unsigned long long)before);
    for (int i = 0; i < 4; i++) {
        uint64_t wanted = before | 1ull << bits[i].bit, inside = 0, by_guest = 0;
        hv_return_t r = hv_vcpu_set_sys_reg(cpu, ACTLR, wanted);
        uint64_t kept = host_get();
        bool seen = access_reg(&actlr, NULL, &inside, &why);
        printf("BITS %s: set from outside %s (%#x), kept = %#llx, the guest sees %#llx%s", bits[i].name, r ? "refused" : "accepted", (unsigned)r, (unsigned long long)kept, (unsigned long long)inside, seen ? "" : why);
        OK(hv_vcpu_set_sys_reg(cpu, ACTLR, before));
        bool done = access_reg(&actlr, &wanted, &by_guest, &why);
        printf("; set by the guest itself: %s%#llx, outside then %#llx\n", done ? "" : why, (unsigned long long)by_guest, (unsigned long long)host_get());
        OK(hv_vcpu_set_sys_reg(cpu, ACTLR, before));
    }
    uint64_t everything = before | 0x72;
    printf("BITS all four from outside: %#x, kept = ", (unsigned)hv_vcpu_set_sys_reg(cpu, ACTLR, everything));
    printf("%#llx\n", (unsigned long long)host_get());
    bool aspsr = false;
    for (int on = 0; on < 2; on++) {
        hv_vcpu_set_sys_reg(cpu, ACTLR, on ? everything : before);
        for (size_t i = 0; i < sizeof others / sizeof *others; i++) {
            const reg *r = &others[i];
            bool ok = access_reg(r, NULL, &v, &why);
            printf("BITS %s with the bits %s: %s", r->name, on ? "on" : "off", ok ? "" : why);
            if (ok) printf("%#llx", (unsigned long long)v);
            if (ok && r->op1 && strcmp(r->name, "AIDR_EL1")) {
                uint64_t old = v, all = 7;
                ok = access_reg(r, &all, &v, &why);
                printf(", 7 written, then %s", ok ? "" : why);
                if (ok) printf("%#llx", (unsigned long long)v);
                access_reg(r, &old, &v, &why);
                if (on && !strcmp(r->name, "ASPSR_EL1")) aspsr = ok;
            }
            printf("\n");
        }
    }
    hv_vcpu_set_sys_reg(cpu, ACTLR, before);
    flags("without EnAPFLG", false, false, 0x3c5);
    for (int user = 0; user < 2; user++) {
        uint64_t state = user ? 0x3c0 : 0x3c5;
        printf("BITS at EL%d, EnAPFLG asked for:\n", user ? 0 : 1);
        hv_vcpu_set_sys_reg(cpu, ACTLR, before | 1 << 4);
        flags("handler that leaves them alone", false, false, state);
        flags("handler that changes them", false, true, state);
        if (aspsr) flags("handler that changes them and puts ASPSR_EL1 back", true, true, state);
    }
    printf("BITS end\n");
    return 0;
}

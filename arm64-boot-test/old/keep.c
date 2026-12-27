/* uvm-old-keep: which registers can hold a number for a guest's kernel, whatever else the Mac does meanwhile? Two VMs with more processors than the Mac has cores write numbers into them, spin or leave
 * the VM, and compare. It first shows how the processor turns down the A12Z's switch in a program, as our answer in ../old/place.c has to see it. Reads no file and writes none. */
#include "chip.h"
#include <Hypervisor/Hypervisor.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

#define BASE 0x800000000ull
#define PIECE 0x4000u
#define MOST 64
#define HVC(n) (0xd4000002u | (n) << 5)
#define MRS(r, t) (0xd5200000u | (r) << 5 | (t))
#define MSR(r, t) (0xd5000000u | (r) << 5 | (t))
static void ok(hv_return_t r, const char *what) { if (r) printf("error: %s: %#x\n", what, (unsigned)r), fflush(stdout), _exit(12); }
#define OK(e) ok(e, #e)
enum { DONE = 7, FAULT = 6, LEAVE = 3 };

static const struct { const char *name; uint32_t r; } may[] = {
    {"TPIDR_EL0", CHIP_REG(3, 3, 13, 0, 2)}, {"SCXTNUM_EL1", CHIP_REG(3, 0, 13, 0, 7)}, {"SCXTNUM_EL0", CHIP_REG(3, 3, 13, 0, 7)}, {"TPIDR2_EL0", CHIP_REG(3, 3, 13, 0, 5)},
    {"DBGBVR5_EL1", CHIP_REG(2, 0, 0, 5, 4)}, {"DBGBVR4_EL1", CHIP_REG(2, 0, 0, 4, 4)}, {"APGAKeyLo_EL1", CHIP_REG(3, 0, 2, 3, 0)}, {"APGAKeyHi_EL1", CHIP_REG(3, 0, 2, 3, 1)}, {"APDBKeyHi_EL1", CHIP_REG(3, 0, 2, 2, 3)},
};
#define N (sizeof may / sizeof *may)

#define LAST(i) ((i) < 8 ? 23 + (i) : 14) /* the guest's registers x4 to x12 count the lost numbers, these hold what was there instead */

static uint8_t *ram;
static uint64_t lost_on[MOST][N], last_on[MOST][N];
static int processors, mode, seed;
static const uint32_t spins[] = {20000, 2000, 2000};

static void *processor(void *arg) {
    int id = (int)(intptr_t)arg;
    uint32_t *code = (uint32_t *)(ram + PIECE * (1 + (unsigned)id));
    uint64_t at = BASE + (uint64_t)((uint8_t *)code - ram);
    hv_vcpu_t cpu;
    hv_vcpu_exit_t *left;
    OK(hv_vcpu_create(&cpu, &left, NULL));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_VBAR_EL1, BASE));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    size_t n = 0;
    for (uint32_t i = 0; i < N; i++) code[n++] = 0xd2800002 | (i + 1) * 0x1111 << 5, code[n++] = 0x8b020260, code[n++] = MSR(may[i].r, 0); /* x0 = x19 + a number of its own */
    code[n++] = 0xd5033fdf, code[n++] = 0xaa1603e3, code[n++] = 0xf1000463, code[n++] = 0x54ffffe1; /* isb; spin x22 times */
    code[n++] = mode ? HVC(LEAVE) : 0xd503201f, code[n++] = 0xd5033fdf;
    for (uint32_t i = 0; i < N; i++) {
        code[n++] = MRS(may[i].r, 1), code[n++] = 0xd2800002 | (i + 1) * 0x1111 << 5, code[n++] = 0x8b020260, code[n++] = 0xeb01001f, code[n++] = 0x54000060; /* cmp x0, x1; b.eq over the next two */
        code[n++] = 0x91000400 | (4 + i) << 5 | (4 + i), code[n++] = 0xaa0103e0 | LAST(i);
    }
    code[n++] = 0x8b130a73, code[n++] = 0x9100d673, code[n++] = 0xf1000694; /* x19 = x19 * 5 + 53; x20-- */
    code[n] = 0x54000001 | ((uint32_t)-(int)n & 0x7ffff) << 5, n++, code[n++] = HVC(DONE);
    __builtin___clear_cache((char *)code, (char *)(code + n));
    int rounds = mode == 2 ? 3000 : 30000;
    OK(hv_vcpu_set_reg(cpu, HV_REG_PC, at)), OK(hv_vcpu_set_reg(cpu, HV_REG_CPSR, 0x3c5));
    OK(hv_vcpu_set_reg(cpu, (hv_reg_t)(HV_REG_X0 + 19), 0x9e3779b97f4a7c15ull * (uint64_t)(id + 1 + 100 * seed))), OK(hv_vcpu_set_reg(cpu, (hv_reg_t)(HV_REG_X0 + 20), (uint64_t)rounds));
    for (uint32_t i = 0; i < N; i++) OK(hv_vcpu_set_reg(cpu, (hv_reg_t)(HV_REG_X0 + 4 + i), 0));
    OK(hv_vcpu_set_reg(cpu, (hv_reg_t)(HV_REG_X0 + 22), spins[mode]));
    for (unsigned leaves = 0;;) {
        OK(hv_vcpu_run(cpu));
        if (left->reason != HV_EXIT_REASON_EXCEPTION) continue;
        uint64_t esr = left->exception.syndrome, pc = 0;
        if (esr >> 26 == 0x16 && (esr & 0xffff) == DONE) break;
        if (esr >> 26 == 0x16 && (esr & 0xffff) == LEAVE) { if (mode == 2 && !(++leaves % 4)) usleep(100 + leaves % 700); continue; }
        OK(hv_vcpu_get_reg(cpu, HV_REG_PC, &pc));
        printf("error: processor %d left with %#llx at %#llx\n", id, (unsigned long long)esr, (unsigned long long)(pc - at));
        break;
    }
    if (!id && !mode && !seed) for (uint32_t i = 0; i < N; i++) {
        uint64_t v = 0;
        hv_return_t e = hv_vcpu_get_sys_reg(cpu, (hv_sys_reg_t)(may[i].r | 1u << 15), &v);
        printf("%s: the framework %s\n", may[i].name, e ? "doesn't know it" : "knows it");
    }
    for (uint32_t i = 0; i < N; i++) OK(hv_vcpu_get_reg(cpu, (hv_reg_t)(HV_REG_X0 + 4 + i), &lost_on[id][i])), OK(hv_vcpu_get_reg(cpu, (hv_reg_t)(HV_REG_X0 + LAST(i)), &last_on[id][i]));
    OK(hv_vcpu_destroy(cpu));
    return NULL;
}

/* The switch and its neighbours, read and written by a program: where the processor goes and what it says. Then "at" and an unprivileged read in the guest's kernel. */
static void turned_down(void) {
    hv_vcpu_t cpu;
    hv_vcpu_exit_t *left;
    OK(hv_vcpu_create(&cpu, &left, NULL));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_VBAR_EL1, BASE));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    uint32_t *code = (uint32_t *)(ram + PIECE);
    const struct { const char *what; uint32_t code[4]; uint64_t cpsr; } ask[] = {
        {"program writes S3_4_c15_c2_7", {MSR(CHIP_REG(3, 4, 15, 2, 7), 0)}, 0}, {"program reads S3_4_c15_c2_7", {MRS(CHIP_REG(3, 4, 15, 2, 7), 0)}, 0}, {"program writes S3_6_c15_c1_5", {MSR(CHIP_REG(3, 6, 15, 1, 5), 0)}, 0},
        {"program runs an unknown instruction", {0}, 0}, {"kernel reads S3_4_c15_c2_7", {MRS(CHIP_REG(3, 4, 15, 2, 7), 0), HVC(DONE)}, 0x3c5},
        {"kernel asks \"at s1e0r\"", {0xd5087840, 0xd5033fdf, MRS(CHIP_REG(3, 0, 7, 4, 0), 0), HVC(DONE)}, 0x3c5}, {"kernel reads as the program", {0xb8400800, HVC(DONE)}, 0x3c5},
    };
    for (size_t i = 0; i < sizeof ask / sizeof *ask; i++) {
        memcpy(code, ask[i].code, sizeof ask[i].code);
        __builtin___clear_cache((char *)code, (char *)(code + 4));
        OK(hv_vcpu_set_reg(cpu, HV_REG_PC, BASE + PIECE)), OK(hv_vcpu_set_reg(cpu, HV_REG_CPSR, ask[i].cpsr)), OK(hv_vcpu_set_reg(cpu, HV_REG_X0, BASE + PIECE));
        OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_ESR_EL1, 0));
        OK(hv_vcpu_run(cpu));
        uint64_t esr = 0, elr = 0, spsr = 0, pc = 0, cpsr = 0, x0 = 0;
        hv_vcpu_get_sys_reg(cpu, HV_SYS_REG_ESR_EL1, &esr), hv_vcpu_get_sys_reg(cpu, HV_SYS_REG_ELR_EL1, &elr), hv_vcpu_get_sys_reg(cpu, HV_SYS_REG_SPSR_EL1, &spsr);
        hv_vcpu_get_reg(cpu, HV_REG_PC, &pc), hv_vcpu_get_reg(cpu, HV_REG_CPSR, &cpsr), hv_vcpu_get_reg(cpu, HV_REG_X0, &x0);
        printf("%s: left with %#llx at %#llx, state %#llx; the guest's kernel sees %#llx from %#llx, state %#llx, x0 %#llx\n", ask[i].what, (unsigned long long)left->exception.syndrome, (unsigned long long)(pc - BASE),
               (unsigned long long)cpsr, (unsigned long long)esr, (unsigned long long)elr, (unsigned long long)spsr, (unsigned long long)x0);
    }
    OK(hv_vcpu_destroy(cpu));
}

static void *end(void *arg) { (void)arg; sleep(60); printf("error: out of time\n"), fflush(stdout), _exit(14); }

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    pid_t child = fork();
    seed = !child;
    ram = mmap(NULL, PIECE * (MOST + 1), PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (ram == MAP_FAILED) return 12;
    int cores = 8;
    size_t size = sizeof cores;
    sysctlbyname("hw.ncpu", &cores, &size, NULL, 0);
    processors = cores + 4 < MOST ? cores + 4 : MOST;
    OK(hv_vm_create(NULL));
    OK(hv_vm_map(ram, BASE, PIECE * (MOST + 1), HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    pthread_t limit, t[MOST];
    pthread_create(&limit, NULL, end, NULL);
    for (unsigned v = 0; v < 16; v++) *(uint32_t *)(ram + v * 0x80) = HVC(FAULT);
    if (!seed) turned_down();
    static const char *const how[] = {"only spinning", "leaving the VM each time", "leaving the VM and sleeping"};
    for (mode = 0; mode < 3; mode++) {
        for (int i = 0; i < processors; i++) pthread_create(&t[i], NULL, processor, (void *)(intptr_t)i);
        for (int i = 0; i < processors; i++) pthread_join(t[i], NULL);
        for (uint32_t i = 0; i < N; i++) {
            uint64_t lost = 0, last = 0;
            int on = 0;
            for (int p = 0; p < processors; p++) if (lost_on[p][i]) lost += lost_on[p][i], last = last_on[p][i], on++;
            printf("VM %d, %d processors on %d cores, %s: %s %s", seed + 1, processors, cores, how[mode], may[i].name, lost ? "LOST" : "kept every number\n");
            if (lost) printf(" its number %llu times on %d processors, once it held %#llx\n", (unsigned long long)lost, on, (unsigned long long)last);
        }
    }
    fflush(stdout);
    if (!seed) waitpid(child, NULL, 0), puts("probe done");
    return 0;
}

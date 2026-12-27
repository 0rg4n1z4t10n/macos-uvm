/* uvm-old-probe: which registers of the A12Z, as the kernel of macOS 11.0 to 11.2 uses them, does Hypervisor.framework give to a guest, pass on to us, or refuse? A guest of a few instructions
 * of our own asks for one register at a time. It also tries the timer without the framework's interrupt controller. Reads no file and writes none. */
#include "chip.h"
#include <Hypervisor/Hypervisor.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define R(op1, crm, op2) CHIP_REG(3, op1, 15, crm, op2)
static const uint32_t asked[] = {
    R(0, 10, 0), R(0, 10, 1), R(0, 11, 0), R(0, 14, 0), R(0, 15, 0), R(0, 1, 0), R(0, 3, 0), R(0, 3, 1), R(0, 4, 0), R(0, 4, 1), R(0, 5, 0), R(0, 9, 0), R(1, 0, 0), R(1, 10,
    0), R(1, 13, 0), R(1, 1, 0), R(1, 2, 0), R(1, 3, 0), R(1, 4, 0), R(1, 5, 0), R(1, 6, 0), R(1, 7, 0), R(1, 8, 0), R(1, 9, 0), R(2, 0, 0), R(2, 10, 0), R(2, 12, 0), R(2,
    13, 0), R(2, 14, 0), R(2, 15, 0), R(2, 1, 0), R(2, 2, 0), R(2, 3, 0), R(2, 4, 0), R(2, 5, 0), R(2, 6, 0), R(2, 7, 0), R(2, 9, 0), R(3, 0, 0), R(3, 10, 0), R(3, 2, 0),
    R(3, 8, 0), R(3, 9, 0), R(4, 0, 0), R(4, 0, 2), R(4, 0, 4), R(4, 11, 0), R(4, 11, 1), R(4, 11, 4), R(4, 11, 5), R(4, 1, 0), R(4, 1, 1), R(4, 1, 2), R(4, 2, 0), R(4, 2,
    1), R(4, 2, 2), R(4, 2, 3), R(4, 2, 4), R(4, 2, 5), R(4, 2, 6), R(4, 2, 7), R(5, 0, 0), R(5, 0, 1), R(5, 1, 1), R(5, 3, 1), R(5, 4, 0), R(5, 5, 0), R(5, 6, 0), R(6, 0,
    0), R(6, 2, 0), R(7, 0, 4), R(7, 0, 5), R(7, 10, 4), R(7, 11, 4), R(7, 11, 5), R(7, 12, 4), R(7, 13, 4), R(7, 14, 4), R(7, 1, 4), R(7, 1, 5), R(7, 2, 5), R(7, 3, 4),
    R(7, 3, 5), R(7, 4, 4), R(7, 4, 5), R(7, 5, 4), R(7, 5, 5), R(7, 6, 4), R(7, 6, 5), R(7, 7, 4), R(7, 7, 5), R(7, 8, 4), R(7, 8, 5), R(7, 9, 4), R(7, 9, 5),
};
#define N (sizeof asked / sizeof *asked)
#define BASE 0x800000000ull
#define SIZE (1u << 20)
#define VECTORS 0x4000u
#define CODE 0x8000u
#define OK(e) do { hv_return_t r_ = (e); if (r_) { printf("error: %s: %#x\n", #e, (unsigned)r_); exit(12); } } while (0)

static hv_vcpu_t cpu;
static hv_vcpu_exit_t *left;
static uint32_t *ram;
enum { DONE = 7, FAULT = 6, FIQ = 5, IRQ = 4 };
#define HVC(n) (0xd4000002u | (n) << 5)
#define MRS(r, t) (0xd5200000u | (r) << 5 | (t))
#define MSR(r, t) (0xd5000000u | (r) << 5 | (t))

static uint64_t get(hv_reg_t r) { uint64_t v = 0; OK(hv_vcpu_get_reg(cpu, r, &v)); return v; }
static void set(hv_reg_t r, uint64_t v) { OK(hv_vcpu_set_reg(cpu, r, v)); }
static uint64_t sys(hv_sys_reg_t r) { uint64_t v = 0; OK(hv_vcpu_get_sys_reg(cpu, r, &v)); return v; }

static double ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }

typedef struct { const char *how; uint64_t value; uint64_t esr; } answer;

/* Runs the code until it says that it's done. A trapped register reads as VALUE. */
static answer run(const uint32_t *code, size_t n, uint64_t x0) {
    memcpy((uint8_t *)ram + CODE, code, n * 4);
    __builtin___clear_cache((char *)ram, (char *)ram + SIZE);
    set(HV_REG_PC, BASE + CODE), set(HV_REG_X0, x0), set(HV_REG_CPSR, 0x3c5);
    answer a = {"works", 0, 0};
    for (int i = 0; i < 100; i++) {
        OK(hv_vcpu_run(cpu));
        if (left->reason != HV_EXIT_REASON_EXCEPTION) { a.how = left->reason == HV_EXIT_REASON_CANCELED ? "never ended" : "another exit"; return a; }
        uint64_t esr = left->exception.syndrome;
        unsigned class = esr >> 26 & 63;
        if (class == 0x18) { a.how = "comes to us", a.esr = esr; set(HV_REG_PC, get(HV_REG_PC) + 4); continue; }
        if (class == 0x16 && (esr & 0xffff) == DONE) { a.value = get(HV_REG_X0); return a; }
        if (class == 0x16 && (esr & 0xffff) == FAULT) { a.how = "refused in the guest", a.esr = sys(HV_SYS_REG_ESR_EL1); return a; }
        a.how = "unexpected exception", a.esr = esr;
        return a;
    }
    return a;
}

static void timer(void) {
    enum { CTL = CHIP_REG(3, 3, 14, 3, 1), TVAL = CHIP_REG(3, 3, 14, 3, 0) };
    /* set the timer 1 ms ahead, allow FIQs, wait in a loop */
    const uint32_t code[] = {MSR(TVAL, 0), MSR(CTL, 1), 0xd5034fffu | 0, 0x14000000u};
    memcpy((uint8_t *)ram + CODE, code, sizeof code);
    ram[CODE / 4 + 2] = 0xd50341ffu; /* msr daifclr, #1 */
    __builtin___clear_cache((char *)ram, (char *)ram + SIZE);
    set(HV_REG_PC, BASE + CODE), set(HV_REG_CPSR, 0x3c5);
    uint64_t hz = 0;
    const uint32_t rate[] = {MRS(CHIP_REG(3, 3, 14, 0, 0), 0), HVC(DONE)};
    hz = run(rate, 2, 0).value;
    memcpy((uint8_t *)ram + CODE, code, 8);
    ram[CODE / 4 + 2] = 0xd50341ffu, ram[CODE / 4 + 3] = 0x14000000u;
    __builtin___clear_cache((char *)ram, (char *)ram + SIZE);
    set(HV_REG_PC, BASE + CODE), set(HV_REG_X0, hz / 1000), set((hv_reg_t)1, 1), set(HV_REG_CPSR, 0x3c5);
    double t = ms(), fired = 0;
    int exits = 0;
    for (; exits < 1000; exits++) {
        OK(hv_vcpu_run(cpu));
        if (left->reason == HV_EXIT_REASON_VTIMER_ACTIVATED) {
            if (!fired) fired = ms() - t;
            OK(hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_FIQ, true));
            OK(hv_vcpu_set_vtimer_mask(cpu, false));
            continue;
        }
        break;
    }
    uint64_t esr = left->exception.syndrome;
    printf("timer: clock %llu Hz, fired after %.2f ms, guest answered after %.2f ms and %d exits, %s, control %#llx\n", (unsigned long long)hz, fired, ms() - t, exits,
           left->reason == HV_EXIT_REASON_EXCEPTION && (esr >> 26 & 63) == 0x16 ? (esr & 0xffff) == FIQ ? "as an FIQ" : (esr & 0xffff) == IRQ ? "as an IRQ" : "otherwise" : "no answer", sys(HV_SYS_REG_CNTV_CTL_EL0));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_CNTV_CTL_EL0, 0));
    OK(hv_vcpu_set_vtimer_mask(cpu, false));
    OK(hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_FIQ, false));
}

/* Which registers would a guest's kernel find free to keep a number of 64 bits in, without leaving the VM? */
static void spare(void) {
    static const struct { const char *name; uint32_t r; } may[] = {
        {"AFSR0_EL1", CHIP_REG(3, 0, 5, 1, 0)}, {"AFSR1_EL1", CHIP_REG(3, 0, 5, 1, 1)}, {"AMAIR_EL1", CHIP_REG(3, 0, 10, 3, 0)}, {"AMAIR2_EL1", CHIP_REG(3, 0, 10, 3, 1)}, {"MAIR2_EL1", CHIP_REG(3, 0, 10, 2, 1)},
        {"PIRE0_EL1", CHIP_REG(3, 0, 10, 2, 2)}, {"PIR_EL1", CHIP_REG(3, 0, 10, 2, 3)}, {"POR_EL1", CHIP_REG(3, 0, 10, 2, 4)}, {"POR_EL0", CHIP_REG(3, 3, 10, 2, 4)}, {"CONTEXTIDR_EL1", CHIP_REG(3, 0, 13, 0, 1)},
        {"SCXTNUM_EL1", CHIP_REG(3, 0, 13, 0, 7)}, {"SCXTNUM_EL0", CHIP_REG(3, 3, 13, 0, 7)}, {"TPIDR2_EL0", CHIP_REG(3, 3, 13, 0, 5)}, {"PAR_EL1", CHIP_REG(3, 0, 7, 4, 0)}, {"CNTP_CVAL_EL0", CHIP_REG(3, 3, 14, 2, 2)},
        {"RGSR_EL1", CHIP_REG(3, 0, 1, 0, 5)}, {"GCR_EL1", CHIP_REG(3, 0, 1, 0, 6)}, {"TFSR_EL1", CHIP_REG(3, 0, 5, 6, 0)}, {"TFSRE0_EL1", CHIP_REG(3, 0, 5, 6, 1)}, {"DBGBVR5_EL1", CHIP_REG(2, 0, 0, 5, 4)}, {"DBGWVR3_EL1", CHIP_REG(2, 0, 0, 3, 6)},
        {"TCR2_EL1", CHIP_REG(3, 0, 2, 0, 3)}, {"SCTLR2_EL1", CHIP_REG(3, 0, 1, 0, 3)}, {"GCSPR_EL1", CHIP_REG(3, 0, 2, 5, 1)}, {"APGAKeyLo_EL1", CHIP_REG(3, 0, 2, 3, 0)},
        {"S3_6_c15_c1_5", CHIP_REG(3, 6, 15, 1, 5)}, {"S3_6_c15_c1_6", CHIP_REG(3, 6, 15, 1, 6)}, {"S3_6_c15_c1_7", CHIP_REG(3, 6, 15, 1, 7)}, {"S3_6_c15_c8_1", CHIP_REG(3, 6, 15, 8, 1)}, {"S3_6_c15_c8_2", CHIP_REG(3, 6, 15, 8, 2)},
    };
    for (size_t i = 0; i < sizeof may / sizeof *may; i++) {
        const uint64_t values[] = {0x4455405464666477, ~0x4455405464666477ull};
        const uint32_t read[] = {MRS(may[i].r, 0), HVC(DONE)}, write[] = {MSR(may[i].r, 0), HVC(DONE)};
        answer before = run(read, 2, 0);
        printf("%s: read %s %#llx", may[i].name, before.how, (unsigned long long)before.value);
        for (int k = 0; k < 2; k++) {
            answer w = run(write, 2, values[k]), r = run(read, 2, 0);
            printf("; written %s, then %s %#llx%s", w.how, r.how, (unsigned long long)r.value, !strcmp(r.how, "works") && r.value == values[k] ? " KEPT" : "");
        }
        printf("\n");
        run(write, 2, before.value);
    }
}

static void *end(void *arg) {
    (void)arg;
    for (int i = 0; i < 40; i++) usleep(500000), i == 20 ? hv_vcpus_exit(&cpu, 1) : 0;
    printf("error: out of time\n");
    fflush(stdout);
    _exit(14);
}

int main(int argc, char **argv) {
    (void)argv;
    setvbuf(stdout, NULL, _IOLBF, 0);
    ram = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (ram == MAP_FAILED) return 12;
    hv_vm_config_t c = hv_vm_config_create();
    uint32_t bits = 0;
    OK(hv_vm_config_get_max_ipa_size(&bits));
    OK(hv_vm_config_set_ipa_size(c, bits));
    OK(hv_vm_create(c));
    OK(hv_vm_map(ram, BASE, SIZE, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    OK(hv_vcpu_create(&cpu, &left, NULL));
    pthread_t limit;
    pthread_create(&limit, NULL, end, NULL);
    for (unsigned v = 0; v < 16; v++) ram[(VECTORS + v * 0x80) / 4] = HVC(v % 4 == 2 ? FIQ : v % 4 == 1 ? IRQ : FAULT);
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_VBAR_EL1, BASE + VECTORS));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    int midr = hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_MIDR_EL1, 0x611f0111), mpidr = hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_MPIDR_EL1, 0x80000000);
    if (argc > 1) return spare(), puts("probe done"), 0;
    const uint32_t ids[][2] = {{CHIP_REG(3, 0, 0, 0, 0), 0}, {CHIP_REG(3, 0, 0, 0, 5), 0}, {CHIP_REG(3, 0, 0, 4, 0), 0}, {CHIP_REG(3, 0, 0, 4, 1), 0}, {CHIP_REG(3, 0, 0, 6, 0), 0}, {CHIP_REG(3, 0, 0, 6, 1), 0},
                               {CHIP_REG(3, 0, 0, 7, 0), 0}, {CHIP_REG(3, 0, 0, 7, 1), 0}, {CHIP_REG(3, 0, 0, 7, 2), 0}, {CHIP_REG(3, 0, 1, 0, 0), 0}, {CHIP_REG(3, 0, 1, 0, 1), 0}};
    printf("memory addresses of %u bits; the A12Z's name could be set: %#x, its place: %#x\nidentity", bits, (unsigned)midr, (unsigned)mpidr);
    for (size_t i = 0; i < sizeof ids / sizeof *ids; i++) {
        const uint32_t code[] = {MRS(ids[i][0], 0), HVC(DONE)};
        printf(" %#x=%#llx", ids[i][0], (unsigned long long)run(code, 2, 0).value);
    }
    printf("\n");
    int count[4] = {0};
    for (size_t i = 0; i < N; i++) {
        uint32_t r = asked[i];
        const uint32_t read[] = {MRS(r, 0), HVC(DONE)}, write[] = {MSR(r, 0), HVC(DONE)};
        answer a = run(read, 2, 0), b = run(write, 2, a.value), again = run(read, 2, 0);
        count[!strcmp(a.how, "works") ? 0 : !strcmp(a.how, "comes to us") ? 1 : !strcmp(a.how, "refused in the guest") ? 2 : 3]++;
        printf("S3_%u_c15_c%u_%u read %s", r >> 11 & 7, r >> 3 & 15, r & 7, a.how);
        if (!strcmp(a.how, "works")) printf(" %#llx, then %#llx", (unsigned long long)a.value, (unsigned long long)again.value);
        else printf(" (%#llx)", (unsigned long long)a.esr);
        printf("; written back %s", b.how);
        if (b.esr) printf(" (%#llx)", (unsigned long long)b.esr);
        printf("\n");
    }
    printf("%zu registers: %d work in the guest, %d come to us, %d are refused in the guest, %d otherwise\n", N, count[0], count[1], count[2], count[3]);
    uint32_t loop[] = {MSR(R(4, 2, 1), 0), 0xf1000400u, 0x54ffffc1u, HVC(DONE)}; /* msr; subs x0, x0, #1; b.ne back */
    memcpy((uint8_t *)ram + CODE, loop, sizeof loop);
    __builtin___clear_cache((char *)ram, (char *)ram + SIZE);
    set(HV_REG_PC, BASE + CODE), set(HV_REG_X0, 100000);
    double t = ms();
    int traps = 0;
    for (; traps < 200000; traps++) {
        OK(hv_vcpu_run(cpu));
        if (left->reason != HV_EXIT_REASON_EXCEPTION || (left->exception.syndrome >> 26 & 63) != 0x18) break;
        set(HV_REG_PC, get(HV_REG_PC) + 4);
    }
    printf("%d times to us and back: %.2f us each\n", traps, traps ? (ms() - t) * 1e3 / traps : 0);
    timer();
    puts("probe done");
    return 0;
}

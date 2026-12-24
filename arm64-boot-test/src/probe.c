#include "hv.h"
#include <mach/vm_map.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

extern const uint8_t pg_start[], pg_end[], pg_calls[], pg_bp[], pg_bp_insn[], pg_pac[], pg_timer[], pg_exits[];

static hv_vcpu_t V;
static hv_vcpu_exit_t *X;
static uint8_t *ram;
static machine m;
static uint64_t *results;

static void setx(int r, uint64_t v) { HV_OK(hv_vcpu_set_reg(V, HV_REG_X0 + (hv_reg_t)r, v)); }
static uint64_t pa(const void *p) { return m.ram_base + (uint64_t)((const uint8_t *)p - pg_start); }

static void *watchdog(void *arg) {
    usleep(*(unsigned *)arg);
    hv_vcpus_exit(&V, 1);
    return NULL;
}

/* Runs until `hvc #7`, a debug exit, or 200 ms. Returns the exception class, or -1 on the time limit. */
static int run(const void *code, uint64_t *count) {
    HV_OK(hv_vcpu_set_reg(V, HV_REG_PC, pa(code)));
    HV_OK(hv_vcpu_set_reg(V, HV_REG_CPSR, 0x3c5));
    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    pthread_t t;
    unsigned us = count ? 5000000 : 200000;
    pthread_create(&t, NULL, watchdog, &us);
    int ec;
    for (;;) {
        HV_OK(hv_vcpu_run(V));
        if (X->reason != HV_EXIT_REASON_EXCEPTION) { ec = -1; break; }
        ec = (int)(X->exception.syndrome >> 26 & 63);
        if (ec == 0x16 && (X->exception.syndrome & 0xffff) == 1) { if (count) ++*count; continue; }
        break;
    }
    pthread_detach(t);
    return ec;
}

int probe_run(void) {
    uint32_t ipa = 0;
    HV_OK(hv_vm_config_get_max_ipa_size(&ipa));
    vm_defaults(&m, 64, 1);
    size_t region = 0;
    HV_OK(hv_gic_get_redistributor_region_size(&region));
    ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    memcpy(ram, pg_start, (size_t)(pg_end - pg_start));
    double t = now_ms();
    vm_create(&m, ram);
    printf("probe vm_create_ms %.3f\n", now_ms() - t);
    t = now_ms();
    hv_vcpu_config_t cfg = hv_vcpu_config_create();
    HV_OK(hv_vcpu_create(&V, &X, cfg));
    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_MPIDR_EL1, 0x80000000));
    printf("probe vcpu_create_ms %.3f\n", now_ms() - t);
    uint64_t dfr = 0;
    HV_OK(hv_vcpu_config_get_feature_reg(cfg, HV_FEATURE_REG_ID_AA64DFR0_EL1, &dfr));
    int bps = (int)(dfr >> 12 & 15) + 1;
    printf("probe ipa_bits %u gicd_size %#llx gicr_region %#zx breakpoints %d\n", ipa, m.gicd_size, region, bps);

    static const uint64_t ids[] = {0xc1000000, 0xc1000001, 0xc1000002, 0xc1000003, 0xc1000004, 0xc1000005, 0xc1000006, 0xc10000f0, 0};
    uint8_t *data = ram + 0x100000;
    results = (uint64_t *)data;
    memcpy(data + 0x8000, ids, sizeof ids);
    setx(20, m.ram_base + 0x100000);
    setx(21, m.ram_base + 0x108000);
    int ec = run(pg_calls, NULL);
    printf("probe id cntfrq %llu isar1 %#llx isar2 %#llx pfr1 %#llx mmfr0 %#llx\n", results[0], results[1], results[2], results[3],
           results[4]);
    printf("probe pac_calls end=%#x", ec);
    for (int i = 0; ids[i]; i++) printf(" %#llx=%#llx", ids[i], results[5 + i]);
    printf("\n");
    if (ec == 0x16 && (X->exception.syndrome & 0xffff) == 0) {
        uint64_t x0;
        HV_OK(hv_vcpu_get_reg(V, HV_REG_X0, &x0));
        printf("probe pac_calls_reach_us yes first=%#llx\n", x0);
    }

    HV_OK(hv_vcpu_set_trap_debug_exceptions(V, true));
    HV_OK(hv_vcpu_set_trap_debug_reg_accesses(V, true));
    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_MDSCR_EL1, 0x8000));
    int good = 0;
    for (int i = 0; i < bps; i++) {
        hv_sys_reg_t vr = (hv_sys_reg_t)(HV_SYS_REG_DBGBVR0_EL1 + 8 * i), cr = (hv_sys_reg_t)(HV_SYS_REG_DBGBCR0_EL1 + 8 * i);
        HV_OK(hv_vcpu_set_sys_reg(V, vr, pa(pg_bp_insn)));
        HV_OK(hv_vcpu_set_sys_reg(V, cr, 0x1e3));
        uint64_t at = 0;
        ec = run(pg_bp, NULL);
        HV_OK(hv_vcpu_get_reg(V, HV_REG_PC, &at));
        if (ec == 0x30 && at == pa(pg_bp_insn)) good++;
        HV_OK(hv_vcpu_set_sys_reg(V, cr, 0));
    }
    printf("probe breakpoint_on_call %d of %d work, last class %#x\n", good, bps, ec);
    HV_OK(hv_vcpu_set_trap_debug_exceptions(V, false));

    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_APIAKEYLO_EL1, 0x1122334455667788));
    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_APIAKEYHI_EL1, 0x99aabbccddeeff00));
    setx(20, m.ram_base + 0x100000);
    results[0] = results[1] = 0;
    ec = run(pg_pac, NULL);
    printf("probe pac_keys end=%#x signed=%#llx back=%#llx want=%#llx\n", ec, results[0], results[1], pa(pg_pac));

    setx(20, m.ram_base + 0x100000);
    setx(22, m.gicr);
    setx(24, m.gicd);
    results[0] = results[1] = 0;
    ec = run(pg_timer, NULL);
    printf("probe timer end=%#x intid=%llu fiq=%s\n", ec, results[0], results[1] == 2 ? "yes" : "no");

    uint64_t n = 0;
    setx(19, 200000);
    t = now_ms();
    ec = run(pg_exits, &n);
    if (n) printf("probe exit_ns %.0f over %llu\n", (now_ms() - t) * 1e6 / (double)n, n);
    fflush(stdout);
    return 0;
}

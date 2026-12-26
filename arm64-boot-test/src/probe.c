#include "hv.h"
#include <libkern/OSCacheControl.h>
#include <mach/vm_map.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

extern const uint8_t pg_start[], pg_end[], pg_calls[], pg_pac[], pg_timer[], pg_exits[], pg_clock[];

static hv_vcpu_t V;
static hv_vcpu_exit_t *X;
static uint8_t *ram;
static machine m;
static uint64_t *results;

static void setx(int r, uint64_t v) { HV_OK(hv_vcpu_set_reg(V, HV_REG_X0 + (hv_reg_t)r, v)); }
static uint64_t pa(const void *p) { return m.ram_base + (uint64_t)((const uint8_t *)p - pg_start); }

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t done = PTHREAD_COND_INITIALIZER;
static bool over;
static unsigned limit_ms;

static void *watchdog(void *arg) {
    struct timespec t = {limit_ms / 1000, (long)(limit_ms % 1000) * 1000000};
    pthread_mutex_lock(&lock);
    while (!over && pthread_cond_timedwait_relative_np(&done, &lock, &t) == 0) {}
    if (!over) hv_vcpus_exit(&V, 1);
    pthread_mutex_unlock(&lock);
    return NULL;
}

/* Runs until `hvc #7` or the time limit. Returns the exception class, or -1 on the time limit. */
static int run(const void *code, uint64_t *count) {
    HV_OK(hv_vcpu_set_reg(V, HV_REG_PC, pa(code)));
    HV_OK(hv_vcpu_set_reg(V, HV_REG_CPSR, 0x3c5));
    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    pthread_t t;
    over = false;
    limit_ms = count ? 5000 : 300;
    pthread_create(&t, NULL, watchdog, NULL);
    int ec;
    for (;;) {
        HV_OK(hv_vcpu_run(V));
        if (X->reason != HV_EXIT_REASON_EXCEPTION) {
            if (X->reason != HV_EXIT_REASON_CANCELED) printf("probe unexpected exit reason %u\n", (unsigned)X->reason);
            ec = -1;
            break;
        }
        ec = (int)(X->exception.syndrome >> 26 & 63);
        if (ec == 0x16 && (X->exception.syndrome & 0xffff) == 1) { if (count) ++*count; continue; }
        if (ec == 0x01) {
            uint64_t at;
            HV_OK(hv_vcpu_get_reg(V, HV_REG_PC, &at));
            HV_OK(hv_vcpu_set_reg(V, HV_REG_PC, at + 4));
            continue;
        }
        break;
    }
    pthread_mutex_lock(&lock);
    over = true;
    pthread_cond_signal(&done);
    pthread_mutex_unlock(&lock);
    pthread_join(t, NULL);
    return ec;
}

static uint64_t guest_counter(void) {
    uint64_t v = 0;
    run(pg_clock, NULL);
    HV_OK(hv_vcpu_get_reg(V, HV_REG_X0, &v));
    return v;
}

int probe_run(void) {
    uint32_t ipa = 0;
    HV_OK(hv_vm_config_get_max_ipa_size(&ipa));
    vm_defaults(&m, 64, 1);
    size_t region = 0;
    HV_OK(hv_gic_get_redistributor_region_size(&region));
    size_t da = 0, ra = 0;
    uint32_t spi = 0, spis = 0;
    HV_OK(hv_gic_get_distributor_base_alignment(&da));
    HV_OK(hv_gic_get_redistributor_base_alignment(&ra));
    HV_OK(hv_gic_get_spi_interrupt_range(&spi, &spis));
    printf("probe gic_alignment %#zx %#zx spis from %u, %u of them\n", da, ra, spi, spis);
    printf("probe ipa_bits %u gicd %#llx size %#llx gicr %#llx size %#llx region %#zx\n", ipa, m.gicd, m.gicd_size, m.gicr, m.gicr_size, region);
    ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    memcpy(ram, pg_start, (size_t)(pg_end - pg_start));
    sys_icache_invalidate(ram, (size_t)(pg_end - pg_start));
    sys_dcache_flush(ram, 0x110000);
    double t = now_ms();
    vm_create(&m, ram);
    printf("probe vm_create_ms %.3f\n", now_ms() - t);
    t = now_ms();
    hv_vcpu_config_t cfg = hv_vcpu_config_create();
    HV_OK(hv_vcpu_create(&V, &X, cfg));
    HV_OK(hv_vcpu_set_sys_reg(V, HV_SYS_REG_MPIDR_EL1, 0x80000000));
    printf("probe vcpu_create_ms %.3f\n", now_ms() - t);

    static const uint64_t ids[] = {0xc1000000, 0xc1000001, 0xc1000002, 0xc1000003, 0xc1000004, 0xc1000005, 0xc1000006, 0xc10000f0, 0};
    uint8_t *data = ram + 0x100000;
    results = (uint64_t *)data;
    memcpy(data + 0x8000, ids, sizeof ids);
    sys_dcache_flush(data, 0x10000);
    setx(20, m.ram_base + 0x100000);
    setx(21, m.ram_base + 0x108000);
    int ec = run(pg_calls, NULL);
    printf("probe id cntfrq %llu isar1 %#llx isar2 %#llx pfr1 %#llx mmfr0 %#llx\n", results[0], results[1], results[2], results[3],
           results[4]);
    printf("probe key_calls end=%#x", ec);
    for (int i = 0; ids[i]; i++) printf(" %#llx=%#llx", ids[i], results[5 + i]);
    printf("\n");
    if (ec == 0x16 && (X->exception.syndrome & 0xffff) == 0) {
        uint64_t x0;
        HV_OK(hv_vcpu_get_reg(V, HV_REG_X0, &x0));
        printf("probe key_calls_reach_us yes first=%#llx\n", x0);
    }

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

    uint64_t c0 = guest_counter(), host_hz;
    double h0 = now_ms();
    usleep(50000);
    uint64_t c1 = guest_counter();
    double rate = (double)(c1 - c0) / (now_ms() - h0) * 1000;
    __asm__("mrs %0, cntfrq_el0" : "=r"(host_hz));
    uint64_t hz = rate > 900e6 ? 1000000000 : 24000000;
    printf("probe clock guest_counts_at %.0f taken_as %llu host_says %llu\n", rate, hz, host_hz);
    save_guest_clock_rate(hz);

    uint64_t n = 0;
    setx(19, 200000);
    t = now_ms();
    ec = run(pg_exits, &n);
    if (n) printf("probe exit_ns %.0f over %llu\n", (now_ms() - t) * 1e6 / (double)n, n);
    fflush(stdout);
    return 0;
}

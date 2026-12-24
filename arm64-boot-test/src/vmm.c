#include "hv.h"
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define MAX_CPUS 16
#define MAX_BPS 16
#define PSCI_ON 0xc4000003ull

typedef struct {
    int id;
    hv_vcpu_t vcpu;
    hv_vcpu_exit_t *exit;
    pthread_t thread;
    _Atomic int ready;
    uint64_t entry, context;
    int bp_site[MAX_BPS];
    uint64_t bp_used[MAX_BPS];
    int nbps;
    uint64_t tick;
    uint64_t debug_regs[128];
} cpu_t;

static const machine *M;
static const boot_layout *L;
static const vm_options *O;
static uint8_t *RAM;
static cpu_t cpus[MAX_CPUS];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t wake = PTHREAD_COND_INITIALIZER;
static _Atomic int stopping;
static const char *stop_reason = "time limit";
static double enter_ms, user_ms, first_text_ms, panic_ms;
static uint64_t site_hits[MAX_SITES], site_spins[MAX_SITES];
static uint64_t n_mmio, n_uart, n_hvc, n_sysreg, n_wfx, n_debug, n_samples, n_vtimer;

double process_start_ms;

double now_ms(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }

void vm_defaults(machine *m, uint64_t mem_mb, int ncpus) {
    memset(m, 0, sizeof *m);
    m->ram_base = 0x100000000;
    m->ram_size = mem_mb << 20;
    m->gicd = 0x10000000;
    m->gicr = 0x10010000;
    m->uart = 0x20010000;
    m->rtc = 0x20050000;
    m->cpus = ncpus;
    size_t s = 0;
    HV_OK(hv_gic_get_distributor_size(&s));
    m->gicd_size = s;
    HV_OK(hv_gic_get_redistributor_size(&s));
    m->gicr_size = s * (size_t)ncpus;
    __asm__("mrs %0, cntfrq_el0" : "=r"(m->timebase));
}

void vm_create(const machine *m, void *ram) {
    hv_vm_config_t c = hv_vm_config_create();
    uint32_t bits = 0;
    HV_OK(hv_vm_config_get_max_ipa_size(&bits));
    HV_OK(hv_vm_config_set_ipa_size(c, bits));
    HV_OK(hv_vm_create(c));
    hv_gic_config_t g = hv_gic_config_create();
    HV_OK(hv_gic_config_set_distributor_base(g, m->gicd));
    HV_OK(hv_gic_config_set_redistributor_base(g, m->gicr));
    HV_OK(hv_gic_create(g));
    HV_OK(hv_vm_map(ram, m->ram_base, m->ram_size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
}

static void stop(const char *why) {
    if (atomic_exchange(&stopping, 1)) return;
    stop_reason = why;
    pthread_mutex_lock(&lock);
    pthread_cond_broadcast(&wake);
    for (int i = 0; i < M->cpus; i++)
        if (atomic_load(&cpus[i].ready)) hv_vcpus_exit(&cpus[i].vcpu, 1);
    pthread_mutex_unlock(&lock);
}

static uint64_t reg(cpu_t *c, unsigned r) {
    uint64_t v = 0;
    if (r < 31) HV_OK(hv_vcpu_get_reg(c->vcpu, HV_REG_X0 + r, &v));
    return v;
}
static void set_reg(cpu_t *c, unsigned r, uint64_t v) {
    if (r < 31) HV_OK(hv_vcpu_set_reg(c->vcpu, HV_REG_X0 + r, v));
}
static uint64_t pc_of(cpu_t *c) {
    uint64_t v;
    HV_OK(hv_vcpu_get_reg(c->vcpu, HV_REG_PC, &v));
    return v;
}
static void set_pc(cpu_t *c, uint64_t v) { HV_OK(hv_vcpu_set_reg(c->vcpu, HV_REG_PC, v)); }
static uint64_t cpsr_of(cpu_t *c) {
    uint64_t v;
    HV_OK(hv_vcpu_get_reg(c->vcpu, HV_REG_CPSR, &v));
    return v;
}
static uint64_t sys(cpu_t *c, hv_sys_reg_t r) {
    uint64_t v = 0;
    HV_OK(hv_vcpu_get_sys_reg(c->vcpu, r, &v));
    return v;
}

static void *ram_at(uint64_t pa, size_t n) {
    if (pa < M->ram_base || pa - M->ram_base > M->ram_size - n) return NULL;
    return RAM + (pa - M->ram_base);
}

static uint64_t translate(cpu_t *c, uint64_t va) {
    if (!(sys(c, HV_SYS_REG_SCTLR_EL1) & 1)) return va;
    uint64_t tcr = sys(c, HV_SYS_REG_TCR_EL1);
    int high = (int)(va >> 55 & 1);
    unsigned bits = 64 - (unsigned)((high ? tcr >> 16 : tcr) & 63);
    unsigned tg = (unsigned)(high ? tcr >> 30 & 3 : tcr >> 14 & 3);
    unsigned shift = high ? (tg == 1 ? 14 : tg == 2 ? 12 : 16) : (tg == 2 ? 14 : tg == 0 ? 12 : 16);
    unsigned per = shift - 3, levels = (bits - shift + per - 1) / per;
    uint64_t table = sys(c, high ? HV_SYS_REG_TTBR1_EL1 : HV_SYS_REG_TTBR0_EL1) & 0xfffffffffffeull & ~((1ull << shift) - 1);
    for (unsigned l = levels; l-- > 0;) {
        unsigned s = shift + per * l;
        uint64_t mask = l == levels - 1 ? (1ull << (bits - s)) - 1 : (1ull << per) - 1;
        uint64_t *e = ram_at(table + ((va >> s & mask) << 3), 8);
        if (!e || !(*e & 1)) return ~0ull;
        uint64_t out = *e & 0xfffffffff000ull;
        if (l == 0 || !(*e & 2)) return (out & ~((1ull << s) - 1)) | (va & ((1ull << s) - 1));
        table = out & ~((1ull << shift) - 1);
    }
    return ~0ull;
}

static void inject_sync(cpu_t *c, uint64_t esr, uint64_t far) {
    uint64_t cpsr = cpsr_of(c), vec = sys(c, HV_SYS_REG_VBAR_EL1);
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_ELR_EL1, pc_of(c)));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_SPSR_EL1, cpsr));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_ESR_EL1, esr));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_FAR_EL1, far));
    set_pc(c, vec + ((cpsr & 0xf) == 0 ? 0x400 : (cpsr & 1) ? 0x200 : 0));
    HV_OK(hv_vcpu_set_reg(c->vcpu, HV_REG_CPSR, 0x3c5));
}

static void uart_char(char ch) {
    static char line[1024];
    static size_t n;
    static double at;
    if (n == 0) at = now_ms();
    if (!first_text_ms) first_text_ms = at;
    if (ch == '\r') return;
    if (ch != '\n' && n < sizeof line - 1) {
        line[n++] = ch;
        return;
    }
    line[n] = 0;
    printf("log %9.2f %s\n", at - enter_ms, line);
    fflush(stdout);
    n = 0;
    if (strstr(line, "panic(cpu") && !panic_ms) panic_ms = now_ms();
}

typedef struct { uint64_t page, reads, writes; } mmio_count;
static mmio_count seen[64];

static uint64_t device(uint64_t pa, unsigned size, bool write, uint64_t v) {
    n_mmio++;
    for (int i = 0; i < 64; i++) {
        if (seen[i].page && seen[i].page != pa >> 16 << 16) continue;
        seen[i].page = pa >> 16 << 16;
        if (write) seen[i].writes++; else seen[i].reads++;
        break;
    }
    static const uint8_t pl031_id[] = {0x31, 0x10, 0x04, 0x00, 0x0d, 0xf0, 0x05, 0xb1};
    uint64_t off = pa & 0xffff;
    if (pa >> 16 == M->uart >> 16) {
        n_uart++;
        if (write && off == 0) uart_char((char)v);
        return off == 0x18 ? 0x90 : 0;
    }
    if (pa >> 12 == M->rtc >> 12) {
        off &= 0xfff;
        if (off == 0) return (uint64_t)time(NULL);
        if (off >= 0xfe0) return pl031_id[(off - 0xfe0) / 4];
        return 0;
    }
    if (pa >> 16 == 0x3024) {
        if (off == 0) return clock_gettime_nsec_np(CLOCK_REALTIME) / 1000;
        if (off == 4) return clock_gettime_nsec_np(CLOCK_REALTIME) / 1000 >> 32;
        if (off == 0x40) return 0xf001;
        return 0;
    }
    if (pa >= 0x40000000 && pa < 0x50000000) return size == 8 ? ~0ull : (1ull << size * 8) - 1;
    return 0;
}

static bool mmio_decode(cpu_t *c, uint64_t pa) {
    uint64_t pc = pc_of(c), ipa = translate(c, pc);
    uint32_t *ip = ram_at(ipa, 4);
    if (!ip) return false;
    uint32_t in = *ip;
    unsigned rt = in & 31, rn = in >> 5 & 31, rt2 = in >> 10 & 31;
    bool simd = in >> 26 & 1, load = in >> 22 & 1, pair = (in >> 27 & 7) == 5;
    unsigned mode, size, count = pair ? 2 : 1;
    int64_t imm;
    if (pair) {
        mode = in >> 23 & 3;
        unsigned opc = in >> 30;
        size = simd ? 4u << opc : opc == 2 ? 8 : 4;
        imm = ((int64_t)(in >> 15 & 0x7f) << 57 >> 57) * size;
    } else if ((in >> 27 & 7) == 7 && (in >> 24 & 3) == 0 && !(in >> 21 & 1)) {
        unsigned idx = in >> 10 & 3;
        mode = idx == 1 ? 1 : idx == 3 ? 3 : 2;
        size = 1u << (in >> 30);
        if (simd && (in >> 23 & 1)) size = 16;
        else if (!simd && (in >> 23 & 1)) load = true;
        imm = (int64_t)(in >> 12 & 0x1ff) << 55 >> 55;
    } else if ((in >> 27 & 7) == 7 && (in >> 24 & 3) == 1) {
        mode = 2;
        size = 1u << (in >> 30);
        if (simd && (in >> 23 & 1)) size = 16;
        imm = 0;
    } else {
        return false;
    }
    for (unsigned i = 0; i < count; i++) {
        unsigned r = i ? rt2 : rt;
        uint64_t q[2] = {0, 0};
        if (simd) {
            hv_simd_fp_uchar16_t f;
            HV_OK(hv_vcpu_get_simd_fp_reg(c->vcpu, HV_SIMD_FP_REG_Q0 + r, &f));
            memcpy(q, &f, 16);
        } else {
            q[0] = reg(c, r);
        }
        for (unsigned o = 0; o < size; o += 8) {
            unsigned s = size < 8 ? size : 8;
            uint64_t got = device(pa + i * size + o, s, !load, q[o / 8]);
            if (load) q[o / 8] = s == 8 ? got : got & ((1ull << s * 8) - 1);
        }
        if (!load) continue;
        if (simd) {
            if (size < 16) q[1] = 0;
            hv_simd_fp_uchar16_t f;
            memcpy(&f, q, 16);
            HV_OK(hv_vcpu_set_simd_fp_reg(c->vcpu, HV_SIMD_FP_REG_Q0 + r, f));
        } else {
            set_reg(c, r, q[0]);
        }
    }
    if (mode == 1 || mode == 3) {
        if (rn == 31) {
            hv_sys_reg_t sp = cpsr_of(c) & 1 ? HV_SYS_REG_SP_EL1 : HV_SYS_REG_SP_EL0;
            HV_OK(hv_vcpu_set_sys_reg(c->vcpu, sp, sys(c, sp) + (uint64_t)imm));
        } else {
            set_reg(c, rn, reg(c, rn) + (uint64_t)imm);
        }
    }
    return true;
}

static void data_abort(cpu_t *c, uint64_t esr, uint64_t pa) {
    if (!(esr >> 24 & 1)) {
        if (!mmio_decode(c, pa)) {
            printf("note a device access at %#llx from %#llx couldn't be decoded\n", pa, pc_of(c));
            stop("undecoded device access");
            return;
        }
    } else {
        unsigned size = 1u << (esr >> 22 & 3), rt = esr >> 16 & 31;
        bool write = esr >> 6 & 1;
        uint64_t v = write ? reg(c, rt) : 0;
        v = device(pa, size, write, v);
        if (!write) {
            if (size < 8) v &= (1ull << size * 8) - 1;
            if (esr >> 21 & 1) v = (uint64_t)((int64_t)(v << (64 - size * 8)) >> (64 - size * 8));
            if (!(esr >> 15 & 1)) v = (uint32_t)v;
            set_reg(c, rt, v);
        }
    }
    set_pc(c, pc_of(c) + 4);
}

static void bp_write(cpu_t *c, int slot, int site) {
    c->bp_site[slot] = site;
    c->bp_used[slot] = ++c->tick;
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, (hv_sys_reg_t)(HV_SYS_REG_DBGBVR0_EL1 + 8 * slot), L->site_va[site]));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, (hv_sys_reg_t)(HV_SYS_REG_DBGBCR0_EL1 + 8 * slot), 0x1e3));
}

static void pac_call_done(cpu_t *c, uint64_t resume) {
    set_reg(c, 0, 0);
    set_pc(c, resume);
}

/* A call that no breakpoint covers fails inside Hypervisor.framework and the kernel then loops on the next instruction. */
static bool leave_spin(cpu_t *c, uint64_t pc) {
    for (int s = 0; s < L->nsites; s++) {
        if (pc != L->site_va[s] + 4) continue;
        site_spins[s]++;
        pac_call_done(c, pc + 4);
        int slot = 0;
        for (int i = 1; i < c->nbps; i++)
            if (c->bp_used[i] < c->bp_used[slot]) slot = i;
        if (c->nbps) bp_write(c, slot, s);
        return true;
    }
    return false;
}

static bool breakpoint(cpu_t *c, uint64_t pc) {
    for (int i = 0; i < c->nbps; i++) {
        if (c->bp_site[i] < 0 || L->site_va[c->bp_site[i]] != pc) continue;
        c->bp_used[i] = ++c->tick;
        site_hits[c->bp_site[i]]++;
        pac_call_done(c, pc + 8);
        return true;
    }
    return false;
}

static void *cpu_main(void *arg);

static uint64_t psci_on(uint64_t mpidr, uint64_t entry, uint64_t context) {
    uint64_t id = mpidr & 0xff;
    if (id >= (uint64_t)M->cpus) return (uint64_t)-2;
    pthread_mutex_lock(&lock);
    cpu_t *c = &cpus[id];
    uint64_t r = (uint64_t)-4;
    if (!c->thread) {
        c->id = (int)id;
        c->entry = entry;
        c->context = context;
        pthread_attr_t a;
        pthread_attr_init(&a);
        pthread_attr_set_qos_class_np(&a, QOS_CLASS_USER_INTERACTIVE, 0);
        pthread_create(&c->thread, &a, cpu_main, c);
        r = 0;
    }
    pthread_mutex_unlock(&lock);
    return r;
}

static void hypercall(cpu_t *c) {
    n_hvc++;
    uint64_t f = reg(c, 0), r = (uint64_t)-1;
    switch (f) {
    case 0x84000000: r = 0x10001; break;
    case 0xc4000003: case 0x84000003: r = psci_on(reg(c, 1), reg(c, 2), reg(c, 3)); break;
    case 0x84000008: stop("the guest powered off"); r = 0; break;
    case 0x84000009: stop("the guest restarted"); r = 0; break;
    case 0x8400000a: r = 0; break;
    case 0xc4000004: r = reg(c, 1) < (uint64_t)M->cpus && cpus[reg(c, 1)].thread ? 0 : 1; break;
    default: {
        static int told;
        if (told++ < 8) printf("note hypercall %#llx from %#llx refused\n", f, pc_of(c));
    }
    }
    set_reg(c, 0, r);
}

static void system_register(cpu_t *c, uint64_t esr) {
    unsigned op0 = esr >> 20 & 3, op2 = esr >> 17 & 7, op1 = esr >> 14 & 7, crn = esr >> 10 & 15, rt = esr >> 5 & 31,
             crm = esr >> 1 & 15;
    bool read = esr & 1;
    n_sysreg++;
    if (op0 == 2 && op1 == 0 && crn == 0) {
        uint64_t *slot = &c->debug_regs[crm << 3 | op2];
        if (read) set_reg(c, rt, *slot);
        else *slot = reg(c, rt);
    } else {
        static int told;
        if (told++ < 40)
            printf("note %s s%u_%u_c%u_c%u_%u from %#llx\n", read ? "read of" : "write to", op0, op1, crn, crm, op2, pc_of(c));
        if (read) set_reg(c, rt, 0);
    }
    set_pc(c, pc_of(c) + 4);
}

typedef struct { const char *name; uint64_t n; } hot;
static hot hist[MAX_KEXTS + 4];

static void sample(cpu_t *c) {
    uint64_t pc = pc_of(c), cpsr = cpsr_of(c);
    if (leave_spin(c, pc)) return;
    if ((cpsr & 0xf) == 0 && !user_ms) {
        user_ms = now_ms();
        printf("stage first_program %.2f\n", user_ms - enter_ms);
        fflush(stdout);
    }
    if (user_ms) return;
    n_samples++;
    const char *name = boot_symbol(L, pc);
    if (!name) name = pc < L->virt_base ? "early start (identity map)" : "other";
    for (int i = 0; i < MAX_KEXTS + 4; i++) {
        if (hist[i].name && hist[i].name != name && strcmp(hist[i].name, name)) continue;
        hist[i].name = name;
        hist[i].n++;
        break;
    }
}

static uint64_t keys[10];
static void make_keys(void) { arc4random_buf(keys, sizeof keys); }

static void load_keys(cpu_t *c) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, make_keys);
    static const hv_sys_reg_t regs[10] = {
        HV_SYS_REG_APIAKEYLO_EL1, HV_SYS_REG_APIAKEYHI_EL1, HV_SYS_REG_APIBKEYLO_EL1, HV_SYS_REG_APIBKEYHI_EL1,
        HV_SYS_REG_APDAKEYLO_EL1, HV_SYS_REG_APDAKEYHI_EL1, HV_SYS_REG_APDBKEYLO_EL1, HV_SYS_REG_APDBKEYHI_EL1,
        HV_SYS_REG_APGAKEYLO_EL1, HV_SYS_REG_APGAKEYHI_EL1};
    for (int i = 0; i < 10; i++) HV_OK(hv_vcpu_set_sys_reg(c->vcpu, regs[i], keys[i]));
}

static void *cpu_main(void *arg) {
    cpu_t *c = arg;
    hv_vcpu_config_t cfg = hv_vcpu_config_create();
    uint64_t dfr = 0;
    HV_OK(hv_vcpu_config_get_feature_reg(cfg, HV_FEATURE_REG_ID_AA64DFR0_EL1, &dfr));
    HV_OK(hv_vcpu_create(&c->vcpu, &c->exit, cfg));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_MPIDR_EL1, 0x80000000ull | (unsigned)c->id));
    HV_OK(hv_vcpu_set_reg(c->vcpu, HV_REG_CPSR, 0x3c5));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_CPACR_EL1, 3 << 20));
    load_keys(c);
    if (!O->patch_kernel && L->nsites) {
        HV_OK(hv_vcpu_set_trap_debug_exceptions(c->vcpu, true));
        HV_OK(hv_vcpu_set_trap_debug_reg_accesses(c->vcpu, true));
        HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_MDSCR_EL1, 0x8000));
        c->nbps = (int)(dfr >> 12 & 15) + 1;
        for (int i = 0; i < c->nbps; i++) {
            c->bp_site[i] = -1;
            if (i < L->nsites) bp_write(c, i, i);
        }
    }
    set_pc(c, c->entry);
    set_reg(c, 0, c->context);
    set_reg(c, 30, c->entry);
    atomic_store(&c->ready, 1);
    if (c->id == 0) enter_ms = now_ms();

    while (!atomic_load(&stopping)) {
        HV_OK(hv_vcpu_run(c->vcpu));
        if (c->exit->reason == HV_EXIT_REASON_CANCELED) {
            sample(c);
            continue;
        }
        if (c->exit->reason == HV_EXIT_REASON_VTIMER_ACTIVATED) {
            n_vtimer++;
            HV_OK(hv_vcpu_set_vtimer_mask(c->vcpu, false));
            continue;
        }
        if (c->exit->reason != HV_EXIT_REASON_EXCEPTION) {
            stop("unknown exit from Hypervisor.framework");
            break;
        }
        uint64_t esr = c->exit->exception.syndrome, pc = pc_of(c);
        switch (esr >> 26 & 63) {
        case 0x01:
            n_wfx++;
            set_pc(c, pc + 4);
            usleep(200);
            break;
        case 0x16: hypercall(c); break;
        case 0x17: set_reg(c, 0, (uint64_t)-1); set_pc(c, pc + 4); break;
        case 0x18: system_register(c, esr); break;
        case 0x24: data_abort(c, esr, c->exit->exception.physical_address); break;
        case 0x30:
            if (!breakpoint(c, pc)) inject_sync(c, esr, pc);
            break;
        case 0x32: case 0x34: case 0x38: case 0x3c:
            n_debug++;
            inject_sync(c, esr, c->exit->exception.virtual_address);
            break;
        default:
            printf("note exception %#llx at pc %#llx va %#llx pa %#llx\n", esr, pc, c->exit->exception.virtual_address,
                   c->exit->exception.physical_address);
            stop("unexpected exception");
        }
    }
    printf("cpu %d stopped at %#llx (%s) cpsr %#llx\n", c->id, pc_of(c), boot_symbol(L, pc_of(c)) ?: "?", cpsr_of(c));
    if (sys(c, HV_SYS_REG_ESR_EL1))
        printf("cpu %d last exception esr %#llx elr %#llx far %#llx\n", c->id, sys(c, HV_SYS_REG_ESR_EL1),
               sys(c, HV_SYS_REG_ELR_EL1), sys(c, HV_SYS_REG_FAR_EL1));
    hv_vcpu_destroy(c->vcpu);
    return NULL;
}

static int by_count(const void *a, const void *b) {
    const hot *x = a, *y = b;
    return x->n < y->n ? 1 : x->n > y->n ? -1 : 0;
}

int vm_boot(const machine *m, uint8_t *ram, const boot_layout *l, const vm_options *o) {
    M = m;
    L = l;
    O = o;
    RAM = ram;
    if (o->patch_kernel) {
        uint32_t nop = 0xd503201f;
        for (int i = 0; i < l->nsites; i++) memcpy(ram + (l->site_va[i] + 4 - l->virt_base), &nop, 4);
    }
    psci_on(0, l->entry_pa, l->bootargs_pa);
    double end = now_ms() + o->seconds * 1000.0;
    while (!atomic_load(&stopping)) {
        usleep((useconds_t)(o->sample_us ? o->sample_us : 5000));
        double t = now_ms();
        if (t > end) stop("time limit");
        if (panic_ms && t > panic_ms + 3000) stop("the guest kernel panicked");
        if (user_ms && t > user_ms + o->after_user_ms) stop("reached the first program");
        if (o->sample_us || l->nsites)
            for (int i = 0; i < m->cpus; i++)
                if (atomic_load(&cpus[i].ready)) hv_vcpus_exit(&cpus[i].vcpu, 1);
    }
    for (int i = 0; i < m->cpus; i++)
        if (cpus[i].thread) pthread_join(cpus[i].thread, NULL);
    double stopped = now_ms();

    printf("stage enter_kernel_after_start %.2f\n", enter_ms - process_start_ms);
    if (first_text_ms) printf("stage first_console_text %.2f\n", first_text_ms - enter_ms);
    printf("stopped after %.0f ms: %s\n", stopped - enter_ms, stop_reason);
    printf("exits device=%llu uart=%llu hypercall=%llu sysreg=%llu wait=%llu debug=%llu timer=%llu\n", n_mmio, n_uart, n_hvc,
           n_sysreg, n_wfx, n_debug, n_vtimer);
    printf("pac sites=%d mode=%s", l->nsites, o->patch_kernel ? "patched" : "breakpoints");
    for (int i = 0; i < l->nsites; i++)
        if (site_hits[i] || site_spins[i]) printf(" %d:%llu/%llu", i, site_hits[i], site_spins[i]);
    printf("\n");
    for (int i = 0; i < 64 && seen[i].page; i++)
        printf("device %#llx reads=%llu writes=%llu\n", seen[i].page, seen[i].reads, seen[i].writes);
    qsort(hist, sizeof hist / sizeof *hist, sizeof *hist, by_count);
    for (int i = 0; i < 25 && hist[i].n; i++)
        printf("time %5.1f%% %s\n", 100.0 * (double)hist[i].n / (double)n_samples, hist[i].name);
    fflush(stdout);
    return user_ms ? 0 : 1;
}

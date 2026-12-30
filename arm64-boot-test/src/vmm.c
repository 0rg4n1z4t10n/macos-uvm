#include "hv.h"
#include "../old/machine.h"
#include "aes.h"
#include "ask.h"
#include "decode.h"
#include "../gfx/gfx.h"
#include "../gfx/plain.h"
#include "../pci/pci.h"
#include "../pci/screen.h"
#include <dispatch/dispatch.h>
#include <libkern/OSCacheControl.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define MAX_CPUS 16
#define PSCI_ON 0xc4000003ull

typedef struct {
    int id;
    hv_vcpu_t vcpu;
    hv_vcpu_exit_t *exit;
    pthread_t thread;
    _Atomic int ready, finished;
    bool started;
    uint64_t entry, context;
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
static int stop_how = VM_FAILED;
static dispatch_semaphore_t ended;
/* For the report, and for the file with the last words of a VM that ended. */
#define NOTE(...) (printf(__VA_ARGS__), fprintf(stderr, __VA_ARGS__))
static double enter_ms, user_ms, first_text_ms, panic_ms, answered_ms;
static uint64_t n_mmio, n_uart, n_hvc, n_sysreg, n_wfx, n_samples, n_vtimer, n_keys[8], clock_offset;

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
    m->timebase = guest_clock_rate();
    if (old_machine) old_defaults(m);
}

bool vm_bus(uint64_t pa, unsigned size, bool write, uint64_t *value) { return screen_access(pa, size, write, value) || pci_access(pa, size, write, value); }

void vm_pci(machine *m) {
    if (old_machine) { old_pci(m); return; }
    m->ecam = 0x40000000;
    m->ecam_size = 0x10000000;
    m->pci_mem = 0x50000000;
    m->pci_mem_size = 0x2fff0000;
    m->msi_frame = 0x1fff0000;
}

void vm_create(const machine *m, void *ram) {
    hv_vm_config_t c = hv_vm_config_create();
    uint32_t bits = 0;
    HV_OK(hv_vm_config_get_max_ipa_size(&bits));
    HV_OK(hv_vm_config_set_ipa_size(c, bits));
    HV_OK(hv_vm_create(c));
    if (!old_machine) {
    hv_gic_config_t g = hv_gic_config_create();
    HV_OK(hv_gic_config_set_distributor_base(g, m->gicd));
    HV_OK(hv_gic_config_set_redistributor_base(g, m->gicr));
    HV_OK(hv_gic_create(g));
    }
    HV_OK(hv_vm_map(ram, m->ram_base, m->ram_size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
}

void vm_stop(int how, const char *why) {
    if (atomic_exchange(&stopping, 1)) return;
    stop_reason = why;
    stop_how = how;
    dispatch_semaphore_signal(ended);
}

static void stop(const char *why) { vm_stop(VM_FAILED, why); }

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
    if (n > M->ram_size || pa < M->ram_base || pa - M->ram_base > M->ram_size - n) return NULL;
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

static char line[1024];
static size_t line_len;

static void uart_char(char ch) {
    if (O->serial && ch != '\r') fputc(ch, O->serial);
#define n line_len
    static double at;
    if (n == 0) at = now_ms();
    if (!first_text_ms) first_text_ms = at;
    if (ch == '\r') return;
    if (ch != '\n' && n < sizeof line - 1) {
        line[n++] = ch;
        return;
    }
    line[n] = 0;
    if (O->serial) fflush(O->serial);
    else printf("log %9.2f %s\n", at - process_start_ms, line);
    n = 0;
    if (strstr(line, "panic(cpu") && !panic_ms) panic_ms = now_ms();
#undef n
}

typedef struct { uint64_t page, reads, writes, pc, first, value; } mmio_count;
static mmio_count seen[64];

static bool aes_mem(void *ctx, uint64_t pa, void *buf, uint32_t len, bool write) {
    void *at = ram_at(pa, len);
    if (!at) return false;
    if (write) memcpy(at, buf, len); else memcpy(buf, at, len);
    return true;
}

static aes_device aes = {.mem = aes_mem};
static pthread_mutex_t aes_lock = PTHREAD_MUTEX_INITIALIZER;

static uint64_t aes_access(uint32_t off, unsigned size, bool write, uint64_t v) {
    static bool line;
    uint64_t r = 0;
    pthread_mutex_lock(&aes_lock);
    for (unsigned o = 0; o < size; o += 4) {
        if (write) aes_write(&aes, off + o, (uint32_t)(v >> 8 * o));
        else r |= (uint64_t)aes_read(&aes, off + o) << 8 * o;
    }
    bool now = aes_interrupt(&aes);
    if (now != line) HV_OK(hv_gic_set_spi(L->aes_irq < 32 ? L->aes_irq + 32 : L->aes_irq, now));
    line = now;
    pthread_mutex_unlock(&aes_lock);
    return r;
}

static _Thread_local int self; /* the processor of this thread, set for an old machine only */
static uint64_t psci_on(uint64_t mpidr, uint64_t entry, uint64_t context);
static struct { uint64_t pa, n, pc; } fine[512];
static uint64_t device(uint64_t pc, uint64_t pa, unsigned size, bool write, uint64_t v) {
    n_mmio++;
    if (getenv("UVM_PROFILE")) for (int i = 0; i < 512; i++) { if (fine[i].n && fine[i].pa != (pa | write)) continue; fine[i].pa = pa | write; fine[i].pc = pc; fine[i].n++; break; }
    if (!old_machine && pa >= M->gicd && pa < M->gicr + M->gicr_size) {
        static int told;
        if (!told++) printf("note the framework passed on an interrupt controller access at %#llx\n", pa);
    }
    for (int i = 0; i < 64; i++) {
        if (seen[i].page && seen[i].page != pa >> 16 << 16) continue;
        if (!seen[i].page) seen[i] = (mmio_count){.page = pa >> 16 << 16, .pc = pc, .first = pa, .value = write ? v : 0};
        if (write) seen[i].writes++; else seen[i].reads++;
        break;
    }
    if (O->graphics && gfx_access(pa, size, write, &v)) return v;
    unsigned starts;
    if (old_machine && old_access(self, pc, pa, size, write, &v, &starts)) {
        for (int i = 1; starts; i++) if (starts >> i & 1) starts &= ~(1u << i), psci_on((uint64_t)i, L->entry_pa & ~0xfffull, 0);
        return v;
    }
    if (M->ecam && vm_bus(pa, size, write, &v)) return v;
    static const uint8_t pl031_id[] = {0x31, 0x10, 0x04, 0x00, 0x0d, 0xf0, 0x05, 0xb1};
    uint64_t off = pa & 0xffff;
    if (pa >> 16 == M->uart >> 16) {
        n_uart++;
        if (write && off == 0) uart_char((char)v);
        return off == 0x18 ? 0x90 : 0;
    }
    if (L->aes_pa[0] && pa >> 14 == L->aes_pa[0] >> 14) return aes_access(pa & 0x3fff, size, write, v);
    if (pa >> 12 == M->rtc >> 12) {
        off &= 0xfff;
        if (off == 0) return (uint64_t)time(NULL);
        if (off == 0xc) return 1;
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
    uint32_t *ip = ram_at(translate(c, pc_of(c)), 4);
    access_t a;
    if (!ip || !decode_access(*ip, &a)) return false;
    for (unsigned i = 0; i < a.count; i++) {
        unsigned r = a.rt[i];
        uint64_t q[2] = {0, 0};
        hv_simd_fp_uchar16_t f;
        if (a.simd) {
            HV_OK(hv_vcpu_get_simd_fp_reg(c->vcpu, HV_SIMD_FP_REG_Q0 + r, &f));
            memcpy(q, &f, 16);
        } else {
            q[0] = reg(c, r);
        }
        for (unsigned o = 0; o < a.size; o += 8) {
            unsigned s = a.size < 8 ? a.size : 8;
            uint64_t got = device(pc_of(c), pa + i * a.size + o, s, !a.load, q[o / 8]);
            if (a.load) q[o / 8] = s == 8 ? got : got & ((1ull << s * 8) - 1);
        }
        if (!a.load) continue;
        if (a.simd) {
            if (a.size < 16) q[1] = 0;
            memcpy(&f, q, 16);
            HV_OK(hv_vcpu_set_simd_fp_reg(c->vcpu, HV_SIMD_FP_REG_Q0 + r, f));
        } else {
            if (a.sign) q[0] = (uint64_t)((int64_t)(q[0] << (64 - a.size * 8)) >> (64 - a.size * 8));
            set_reg(c, r, a.wide ? q[0] : (uint32_t)q[0]);
        }
    }
    if (!a.writeback) return true;
    if (a.rn == 31) {
        hv_sys_reg_t sp = cpsr_of(c) & 1 ? HV_SYS_REG_SP_EL1 : HV_SYS_REG_SP_EL0;
        HV_OK(hv_vcpu_set_sys_reg(c->vcpu, sp, sys(c, sp) + (uint64_t)a.offset));
    } else {
        set_reg(c, a.rn, reg(c, a.rn) + (uint64_t)a.offset);
    }
    return true;
}

static void data_abort(cpu_t *c, uint64_t esr, uint64_t pa) {
    if (O->plain && screen_touched(pa)) return;
    if (!(esr >> 24 & 1)) {
        if (!mmio_decode(c, pa)) {
            uint32_t *in = ram_at(translate(c, pc_of(c)), 4);
            printf("note a device access at %#llx from %#llx couldn't be decoded: %#x\n", pa, pc_of(c), in ? *in : 0);
            stop("undecoded device access");
            return;
        }
    } else {
        unsigned size = 1u << (esr >> 22 & 3), rt = esr >> 16 & 31;
        bool write = esr >> 6 & 1;
        uint64_t v = write ? reg(c, rt) : 0;
        v = device(pc_of(c), pa, size, write, v);
        if (!write) {
            if (size < 8) v &= (1ull << size * 8) - 1;
            if (esr >> 21 & 1) v = (uint64_t)((int64_t)(v << (64 - size * 8)) >> (64 - size * 8));
            if (!(esr >> 15 & 1)) v = (uint32_t)v;
            set_reg(c, rt, v);
        }
    }
    set_pc(c, pc_of(c) + 4);
}

static uint64_t keys[10];
static const hv_sys_reg_t key_regs[10] = {
    HV_SYS_REG_APIAKEYLO_EL1, HV_SYS_REG_APIAKEYHI_EL1, HV_SYS_REG_APDAKEYLO_EL1, HV_SYS_REG_APDAKEYHI_EL1,
    HV_SYS_REG_APGAKEYLO_EL1, HV_SYS_REG_APGAKEYHI_EL1, HV_SYS_REG_APIBKEYLO_EL1, HV_SYS_REG_APIBKEYHI_EL1,
    HV_SYS_REG_APDBKEYLO_EL1, HV_SYS_REG_APDBKEYHI_EL1};

static uint64_t mix(uint64_t x) {
    x = (x ^ x >> 30) * 0xbf58476d1ce4e5b9ull;
    x = (x ^ x >> 27) * 0x94d049bb133111ebull;
    return x ^ x >> 31;
}

static void set_b_keys(cpu_t *c, uint64_t id) {
    for (int i = 6; i < 10; i++) HV_OK(hv_vcpu_set_sys_reg(c->vcpu, key_regs[i], mix(keys[i] ^ id)));
}

static void set_all_keys(cpu_t *c) {
    for (int i = 0; i < 6; i++) HV_OK(hv_vcpu_set_sys_reg(c->vcpu, key_regs[i], keys[i]));
    set_b_keys(c, 0);
}

/* The public framework has no separate A keys for user space, so the per-process diversifier can't be honoured. */
static void key_call(cpu_t *c) {
    uint64_t f = reg(c, 0);
    if (!n_keys[f & 7]++) printf("stage first_key_call_%llu %.2f\n", f & 7, now_ms() - process_start_ms);
    if (f == 0xc1000001) for (unsigned i = 1; i <= 4; i++) set_reg(c, i, 0);
    /* The key of arm64e programs. XNU takes 0 for "don't sign", and then the first signed pointer of the library cache ends the program. */
    if (f == 0xc1000001) set_reg(c, 3, mix(keys[0]) | 1);
    if (f == 0xc1000003) set_b_keys(c, reg(c, 1));
    if (f < 0xc1000000 || f > 0xc1000006 || f == 0xc1000002 || f == 0xc1000006) {
        static int told;
        if (told++ < 8) NOTE("note unknown key call %#llx from %#llx\n", f, pc_of(c));
    }
    set_reg(c, 0, 0);
}

static uint64_t psci_on(uint64_t mpidr, uint64_t entry, uint64_t context) {
    uint64_t id = mpidr & 0xff, r = (uint64_t)-4;
    if (id >= (uint64_t)M->cpus) return (uint64_t)-2;
    pthread_mutex_lock(&lock);
    cpu_t *c = &cpus[id];
    if (!c->started) {
        c->entry = entry;
        c->context = context;
        c->started = true;
        pthread_cond_broadcast(&wake);
        r = 0;
    }
    pthread_mutex_unlock(&lock);
    return r;
}

/* Parks the CPU until the guest starts it. Returns false when the run is over. */
static bool wait_for_start(cpu_t *c) {
    pthread_mutex_lock(&lock);
    while (!c->started && !atomic_load(&stopping)) pthread_cond_wait(&wake, &lock);
    pthread_mutex_unlock(&lock);
    if (atomic_load(&stopping)) return false;
    HV_OK(hv_vcpu_set_reg(c->vcpu, HV_REG_CPSR, 0x3c5));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_CPACR_EL1, 3 << 20));
    for (size_t i = 0; i < sizeof spare_registers / sizeof *spare_registers; i++) hv_vcpu_set_sys_reg(c->vcpu, (hv_sys_reg_t)spare_registers[i], 0);
    hv_vcpu_set_sys_reg(c->vcpu, (hv_sys_reg_t)0xc081, 0);
    /* Memory in the order that Intel programs expect, which Rosetta relies on: a bit of ACTLR_EL1 (3, 0, 1, 0, 1). Only for a try, since macOS sets it itself for such programs. */
    if (getenv("UVM_TSO")) {
        uint64_t before = 0, after = 0;
        const hv_sys_reg_t actlr = (hv_sys_reg_t)0xc081;
        int got = hv_vcpu_get_sys_reg(c->vcpu, actlr, &before), set = hv_vcpu_set_sys_reg(c->vcpu, actlr, before | (strtoull(getenv("UVM_TSO"), NULL, 0) ?: 2));
        hv_vcpu_get_sys_reg(c->vcpu, actlr, &after);
        fprintf(stderr, "processor %d, memory in Intel's order: %#x %#x, %#llx before, %#llx after\n", c->id, got, set, (unsigned long long)before, (unsigned long long)after);
    }
    if (!old_machine) set_all_keys(c);
    set_pc(c, c->entry);
    set_reg(c, 0, c->context);
    set_reg(c, 30, c->entry);
    if (c->id == 0) enter_ms = now_ms();
    return true;
}

static void hypercall(cpu_t *c) {
    n_hvc++;
    uint64_t f = reg(c, 0), r = (uint64_t)-1;
    switch (f) {
    case 0x84000000: r = 0x10001; break;
    case 0x84000002:
        pthread_mutex_lock(&lock);
        c->started = false;
        pthread_mutex_unlock(&lock);
        wait_for_start(c);
        return;
    case 0xc4000003: case 0x84000003: r = psci_on(reg(c, 1), reg(c, 2), reg(c, 3)); break;
    case 0x84000008: vm_stop(VM_POWERED_OFF, "the guest powered off"); r = 0; break;
    case 0x84000009: vm_stop(VM_RESTARTED, "the guest restarted"); r = 0; break;
    case 0x8400000a: {
        uint64_t q = reg(c, 1);
        if (q == 0x84000000 || q == 0x84000002 || q == PSCI_ON || q == 0x84000003 || q == 0xc4000004 || q == 0x84000008 || q == 0x84000009) r = 0;
        break;
    }
    case 0xc4000004: r = reg(c, 1) < (uint64_t)M->cpus && cpus[reg(c, 1)].started ? 0 : 1; break;
    default: {
        static int told;
        if (told++ < 8) printf("note hypercall %#llx from %#llx refused\n", f, pc_of(c));
    }
    }
    set_reg(c, 0, r);
}

typedef struct { uint32_t key; uint64_t pc, n, value; } reg_count;
static reg_count regs_seen[64];

static void system_register(cpu_t *c, uint64_t esr) {
    unsigned rt = esr >> 5 & 31;
    uint32_t key = (uint32_t)esr & 0x3ffc1e;
    bool read = esr & 1;
    uint64_t value = 0;
    n_sysreg++;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < 64; i++) {
        if (regs_seen[i].n && regs_seen[i].key != key) continue;
        if (!regs_seen[i].n++) regs_seen[i].pc = pc_of(c), regs_seen[i].key = key;
        if (!read) regs_seen[i].value = reg(c, rt);
        value = regs_seen[i].value;
        break;
    }
    pthread_mutex_unlock(&lock);
    unsigned op0 = esr >> 20 & 3, op2 = esr >> 17 & 7, op1 = esr >> 14 & 7, crn = esr >> 10 & 15, crm = esr >> 1 & 15;
    bool counter = op0 == 3 && op1 == 3 && crn == 14 && crm == 0 && (op2 == 1 || op2 == 5);
    if (old_machine) value = old_register(c->id, pc_of(c), esr, read ? 0 : reg(c, rt)), counter = false;
    if (read) set_reg(c, rt, counter ? mach_absolute_time() - clock_offset : value);
    set_pc(c, pc_of(c) + 4);
}

typedef struct { const char *name; uint64_t n; } hot;
static hot hist[MAX_KEXTS + 4];
#define KERNEL_PAGES 4096
static struct { uint32_t page, n; } kernel_pages[KERNEL_PAGES];

static bool waiting(cpu_t *c, uint64_t pc) {
    for (uint64_t a = pc - 4; a <= pc; a += 4) {
        uint32_t *in = ram_at(translate(c, a), 4);
        if (in && (*in == 0xd503207f || *in == 0xd503205f)) return true;
    }
    return false;
}

static int profile_us;
static uint64_t by_class[64], p_user, p_wait, p_kernel, p_other;
static struct { uint64_t at, n; } spots[1 << 17];
static void profile(cpu_t *c) {
    uint64_t pc = pc_of(c);
    if ((cpsr_of(c) & 0xf) == 0) { p_user++; return; }
    if (waiting(c, pc)) { p_wait++; return; }
    for (int i = 0; i < L->nkexts; i++) {
        if (pc < L->kexts[i].lo || pc >= L->kexts[i].hi) continue;
        if (strcmp(L->kexts[i].name, "com.apple.kernel")) break;
        uint64_t at = (pc - L->kexts[i].lo) >> 6;
        p_kernel++;
        for (uint64_t h = at * 0x9e3779b97f4a7c15ull >> 47;; h = (h + 1) & 0x1ffff) if (!spots[h].n || spots[h].at == at) { spots[h].at = at, spots[h].n++; break; }
        return;
    }
    p_other++;
}
static int by_spot(const void *a, const void *b) { uint64_t x = ((const uint64_t *)a)[1], y = ((const uint64_t *)b)[1]; return x < y ? 1 : x > y ? -1 : 0; }
static void profile_say(void) {
    fprintf(stderr, "PROF exits device=%llu hypercall=%llu sysreg=%llu wait=%llu timer=%llu\nPROF class", n_mmio, n_hvc, n_sysreg, n_wfx, n_vtimer);
    for (int i = 0; i < 64; i++) if (by_class[i]) fprintf(stderr, " %#x:%llu", i, by_class[i]);
    fprintf(stderr, "\nPROF samples user %llu wait %llu kernel %llu other %llu\n", p_user, p_wait, p_kernel, p_other);
    for (int i = 0; i < 64 && regs_seen[i].n; i++) { uint32_t k = regs_seen[i].key; fprintf(stderr, "PROF register s%u_%u_c%u_c%u_%u %llu times from %#llx\n", k >> 20 & 3, k >> 14 & 7, k >> 10 & 15, k >> 1 & 15, k >> 17 & 7, regs_seen[i].n, regs_seen[i].pc); }
    for (int i = 0; i < 512 && fine[i].n; i++) if (fine[i].n > 200) fprintf(stderr, "PROF device %#llx %s %llu times, last from %#llx\n", fine[i].pa & ~1ull, fine[i].pa & 1 ? "written" : "read", fine[i].n, fine[i].pc);
    qsort(spots, 1 << 17, sizeof *spots, by_spot);
    uint64_t lo = 0; for (int i = 0; i < L->nkexts; i++) if (!strcmp(L->kexts[i].name, "com.apple.kernel")) lo = L->kexts[i].lo;
    fprintf(stderr, "PROF kernel at %#llx slide %#llx\n", lo, 0ull);
    for (int i = 0; i < 400 && spots[i].n; i++) fprintf(stderr, "SPOT %llu %#llx\n", spots[i].n, spots[i].at << 6);
}

static void sample(cpu_t *c) {
    if (profile_us) { profile(c); return; }
    uint64_t pc = pc_of(c), cpsr = cpsr_of(c);
    if ((cpsr & 0xf) == 0 && !user_ms) {
        user_ms = now_ms();
        printf("stage first_program %.2f\n", user_ms - process_start_ms);
    }
    if (user_ms || c->id) return;
    n_samples++;
    const char *name = waiting(c, pc) ? "waiting" : boot_symbol(L, pc);
    if (!name) name = pc < L->virt_base ? "early start (identity map)" : "other";
    for (int i = 0; i < MAX_KEXTS + 4; i++) {
        if (hist[i].name && strcmp(hist[i].name, name)) continue;
        hist[i].name = name;
        hist[i].n++;
        break;
    }
    for (int i = 0; i < L->nkexts; i++) {
        if (strcmp(L->kexts[i].name, "com.apple.kernel") || pc < L->kexts[i].lo || pc >= L->kexts[i].hi) continue;
        uint64_t page = (pc - L->kexts[i].lo) >> 12;
        if (page < KERNEL_PAGES && strcmp(name, "waiting")) kernel_pages[page].n++;
    }
}

static void *cpu_main(void *arg) {
    cpu_t *c = arg;
    hv_vcpu_config_t cfg = hv_vcpu_config_create();
    /* One after the other: when they were created all at once, an interrupt that processor 0 sent itself was lost in some starts, and macOS 11.3 waits for it for ever. */
    while (c->id && !atomic_load(&(c - 1)->ready)) sched_yield();
    HV_OK(hv_vcpu_create(&c->vcpu, &c->exit, cfg));
    HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_MPIDR_EL1, 0x80000000ull | (unsigned)c->id));
    /* No Mac with the matrix instructions (SME) ran a macOS before 15. Under emulation 14.6.1 panicked when it was given large ones, so an older kernel gets a processor without. */
    uint64_t features;
    if (L->darwin && L->darwin < 2400 && !hv_vcpu_get_sys_reg(c->vcpu, HV_SYS_REG_ID_AA64PFR1_EL1, &features))
        HV_OK(hv_vcpu_set_sys_reg(c->vcpu, HV_SYS_REG_ID_AA64PFR1_EL1, features & ~(0xfull << 24)));
    HV_OK(hv_vcpu_set_vtimer_offset(c->vcpu, clock_offset));
    hv_ipa_t frame = 0;
    if (old_machine) old_new_processor(self = c->id, c->vcpu);
    else HV_OK(hv_gic_get_redistributor_base(c->vcpu, &frame));
    if (!old_machine && frame != M->gicr + (uint64_t)c->id * (M->gicr_size / (uint64_t)M->cpus))
        printf("note cpu %d has its redistributor at %#llx\n", c->id, frame);
    atomic_store(&c->ready, 1);
    wait_for_start(c);

    while (!atomic_load(&stopping)) {
        if (old_machine) old_before(c->id);
        hv_return_t ran = hv_vcpu_run(c->vcpu);
        if (ran != HV_SUCCESS) {
            NOTE("note cpu %d: hv_vcpu_run returned %#x\n", c->id, (unsigned)ran);
            stop("the hypervisor refused to run a processor");
            break;
        }
        if (c->exit->reason == HV_EXIT_REASON_CANCELED) {
            sample(c);
            continue;
        }
        if (c->exit->reason == HV_EXIT_REASON_VTIMER_ACTIVATED) {
            n_vtimer++;
            if (old_machine) { old_timer(c->id); continue; }
            HV_OK(hv_vcpu_set_vtimer_mask(c->vcpu, false));
            continue;
        }
        if (c->exit->reason != HV_EXIT_REASON_EXCEPTION) {
            NOTE("note cpu %d: exit reason %u\n", c->id, (unsigned)c->exit->reason);
            stop("unknown exit from Hypervisor.framework");
            break;
        }
        uint64_t esr = c->exit->exception.syndrome, pc = pc_of(c);
        if (profile_us) by_class[esr >> 26 & 63]++;
        switch (esr >> 26 & 63) {
        case 0x01:
            n_wfx++;
            set_pc(c, pc + 4);
            if (!(esr & 1)) old_machine ? old_sleep(c->id) : (void)usleep(50);
            break;
        case 0x16: if ((esr & 0xffff) == 1) key_call(c); else if ((esr & 0xffff) == HALTED) vm_stop(VM_POWERED_OFF, "the guest powered off"); else hypercall(c); break;
        case 0x17: set_reg(c, 0, (uint64_t)-1); set_pc(c, pc + 4); break;
        case 0x18: system_register(c, esr); break;
        case 0x24: data_abort(c, esr, c->exit->exception.physical_address); break;
        default:
            NOTE("note exception %#llx at pc %#llx va %#llx pa %#llx\n", esr, pc, c->exit->exception.virtual_address,
                   c->exit->exception.physical_address);
            stop("unexpected exception");
        }
    }
    if (!c->started) goto out;
    printf("cpu %d stopped at %#llx (%s) cpsr %#llx\n", c->id, pc_of(c), boot_symbol(L, pc_of(c)) ?: "?", cpsr_of(c));
    if (sys(c, HV_SYS_REG_ESR_EL1))
        printf("cpu %d last exception esr %#llx elr %#llx far %#llx\n", c->id, sys(c, HV_SYS_REG_ESR_EL1),
               sys(c, HV_SYS_REG_ELR_EL1), sys(c, HV_SYS_REG_FAR_EL1));
    printf("cpu %d state lr %#llx sp0 %#llx sp1 %#llx spsr %#llx vbar %#llx sctlr %#llx ttbr1 %#llx x0 %#llx x1 %#llx\n", c->id, reg(c, 30),
           sys(c, HV_SYS_REG_SP_EL0), sys(c, HV_SYS_REG_SP_EL1), sys(c, HV_SYS_REG_SPSR_EL1), sys(c, HV_SYS_REG_VBAR_EL1),
           sys(c, HV_SYS_REG_SCTLR_EL1), sys(c, HV_SYS_REG_TTBR1_EL1), reg(c, 0), reg(c, 1));
    printf("cpu %d called from", c->id);
    uint64_t fp = reg(c, 29);
    for (int i = 0; i < 16; i++) {
        uint64_t *frame = fp ? ram_at(translate(c, fp), 16) : NULL;
        if (!frame || !frame[1]) break;
        printf(" %#llx", frame[1] >> 55 & 1 ? frame[1] | 0xffff800000000000ull : frame[1] & 0x7fffffffffffull);
        fp = frame[0];
    }
    printf("\n");
out:
    atomic_store(&c->finished, 1);
    hv_vcpu_destroy(c->vcpu);
    return NULL;
}

static void *pci_ram(void *ctx, uint64_t pa, uint64_t len) { return ram_at(pa, len); }

static void screen_map(void *memory, uint64_t pa, uint64_t len, bool there, bool writable) {
    static uint64_t at;
    uint64_t may = HV_MEMORY_READ | (writable ? HV_MEMORY_WRITE : 0);
    if (!there) HV_OK(hv_vm_unmap(pa, len));
    else if (at != pa) HV_OK(hv_vm_map(memory, pa, len, may));
    else HV_OK(hv_vm_protect(pa, len, may));
    at = there ? pa : 0;
}

static void pci_interrupt(void *ctx, uint32_t id) {
    HV_OK(hv_gic_set_spi(id, true));
    HV_OK(hv_gic_set_spi(id, false));
}

static void pci_line(void *ctx, uint32_t id, bool up) { HV_OK(hv_gic_set_spi(id, up)); }

/* These two lines are listed as levels, but the framework only says that something happened. Marked as pending, it stays until it's taken. */
static void graphics_interrupt(void *ctx, uint32_t id) {
    HV_OK(hv_gic_set_spi(id, true));
    HV_OK(hv_gic_set_distributor_reg(HV_GIC_DISTRIBUTOR_REG_GICD_ISPENDR1, 1u << (id - 32)));
    HV_OK(hv_gic_set_spi(id, false));
}

enum { AGENT_PORT = 7070, READY_PORT = 7071, GUEST = 3 };

static void *ask(void *arg) {
    int listener = *(int *)arg;
    static char out[1 << 18];
    if (ask_ready(listener, O->seconds * 1000)) return NULL;
    printf("stage agent_ready %.2f\n", now_ms() - process_start_ms);
    for (int i = 0; i < O->ncommands && !atomic_load(&stopping); i++) {
        const vm_command *c = &O->commands[i];
        double t = now_ms(), end;
        int status;
        while ((status = ask_run(O->vsock_dir, GUEST, AGENT_PORT, c->json, out, sizeof out, c->wait_ms)) && c->again && now_ms() < t + c->wait_ms && !atomic_load(&stopping)) usleep(20000);
        end = now_ms();
        if (!i && status >= 0) answered_ms = end;
        if (!status) printf("stage %s %.2f\n", c->stage, end - process_start_ms);
        FILE *to = c->save ? fopen(c->save, "w") : NULL;
        if (to) fputs(out, to), fclose(to);
        printf("%s took %.2f ms, status %d: %s\n", c->stage, end - t, status, to ? "kept in a file" : out);
    }
    stop(answered_ms ? "the commands were answered" : "the guest's agent didn't answer the command");
    return NULL;
}

static bool print_panic(FILE *to) {
    const char *at = ram_at(M->ram_base + M->ram_size - 0x1000000, 0x1fc000), *end = at + 0x1fc000 - 6;
    for (const char *p = at; p < end; p++) {
        if (memcmp(p, "panic(", 6)) continue;
        int n = 0;
        while (n < 6000 && p + n < end && (p[n] == '\n' || p[n] == '\t' || (p[n] >= 32 && p[n] < 127))) n++;
        fprintf(to, "guest's panic text: %.*s\n", n, p);
        return true;
    }
    return false;
}

static int by_page_count(const void *a, const void *b) {
    uint32_t x = ((const uint32_t *)a)[1], y = ((const uint32_t *)b)[1];
    return x < y ? 1 : x > y ? -1 : 0;
}

static int by_count(const void *a, const void *b) {
    const hot *x = a, *y = b;
    return x->n < y->n ? 1 : x->n > y->n ? -1 : 0;
}

/* The Mac hands over a VM's memory page by page, when the VM first touches each one, and that processor waits. So one more processor, which the VM's kernel doesn't know of, looks at
 * the first pages that the kernel gives out before it does. Threads of the Mac can't do that: what they touch still isn't in the VM's own tables. */
static void *look_ahead(void *arg) {
    /* ldrb w2, [x0]; add x0, x0, #0x4000; cmp x0, x1; b.lo 0b; hvc #0 */
    static const uint32_t code[] = {0x39400002, 0x91401000, 0xeb01001f, 0x54ffffa3, 0xd4000002};
    const uint64_t at = M->ram_base + ((M->ram_size + (1ull << 31)) & ~((1ull << 30) - 1)), step = 64 << 14;
    uint64_t next = L->top_pa, end = next + ((uint64_t)O->ahead_mb << 20), bad = 0;
    if (end > M->ram_base + M->ram_size - (256ull << 20)) end = M->ram_base + M->ram_size - (256ull << 20);
    hv_vcpu_t v;
    hv_vcpu_exit_t *e;
    double t = now_ms();
    uint32_t *page = mmap(NULL, 16384, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (page == MAP_FAILED) return arg;
    memcpy(page, code, sizeof code);
    sys_dcache_flush(page, 16384);
    sys_icache_invalidate(page, 16384);
    if (hv_vm_map(page, at, 16384, HV_MEMORY_READ | HV_MEMORY_EXEC) || hv_vcpu_create(&v, &e, hv_vcpu_config_create())) return fprintf(stderr, "note the memory isn't taken over ahead\n"), arg;
    hv_vcpu_set_sys_reg(v, HV_SYS_REG_MPIDR_EL1, 0x80000000ull | (unsigned)M->cpus);
    while (next < end && bad < 20 && !atomic_load(&stopping)) {
        hv_vcpu_set_reg(v, HV_REG_X0, next);
        hv_vcpu_set_reg(v, (hv_reg_t)1, next + step);
        hv_vcpu_set_reg(v, HV_REG_PC, at);
        hv_vcpu_set_reg(v, HV_REG_CPSR, 0x3c5);
        if (hv_vcpu_run(v)) break;
        if (e->reason == HV_EXIT_REASON_EXCEPTION && e->exception.syndrome >> 26 == 0x16) next += step;
        else bad++;
    }
    hv_vcpu_destroy(v);
    printf("stage memory_ahead %.2f, %llu MB in %.0f ms%s\n", now_ms() - process_start_ms, (next - L->top_pa) >> 20, now_ms() - t, next < end ? ", then it stopped" : "");
    return arg;
}

int vm_boot(const machine *m, uint8_t *ram, const boot_layout *l, const vm_options *o) {
    M = m;
    L = l;
    O = o;
    RAM = ram;
    arc4random_buf(keys, sizeof keys);
    int left_out = key_calls_change(ram, l, o->shared_keys, o->all_key_calls);
    printf("stage key_calls_left_out %d of %d\n", left_out, l->nsites);
    double t0 = now_ms();
    uint8_t *code = ram + (l->load_start - m->ram_base);
    size_t code_len = l->ramdisk_pa - l->load_start;
    if (o->kernel_mapped) {
        sys_dcache_flush(code, l->kc_pa - l->load_start);
        sys_dcache_flush(ram + (l->dt_pa - m->ram_base), l->ramdisk_pa - l->dt_pa);
        code = ram + ((l->entry_pa & ~0x1fffffull) - m->ram_base);
        code_len = 0x200000;
    }
    sys_icache_invalidate(code, code_len);
    sys_dcache_flush(code, code_len);
    printf("stage caches_cleaned_in %.2f\n", now_ms() - t0);

    int listener = -1;
    pthread_t asker;
    ended = dispatch_semaphore_create(0);
    if (o->vsock_dir) {
        pci_config pci = {.ecam = m->ecam, .ecam_size = m->ecam_size, .mem = m->pci_mem, .mem_size = m->pci_mem_size, .msi_frame = m->msi_frame,
                          .msi_base_spi = old_machine ? -32u : 0x80, .msi_spis = old_machine ? 480 : 128, .ram = pci_ram, .interrupt = old_machine ? old_message : pci_interrupt, .line = l->pci_lines ? pci_line : NULL, .line_base = l->pci_line_base};
        if (o->commands) listener = ask_listen(o->vsock_dir, READY_PORT);
        if ((o->commands && listener < 0) || pci_start(&pci, GUEST, o->vsock_dir) || (o->add_devices && o->add_devices())) {
            printf("error: the devices can't be made in %s\n", o->vsock_dir);
            return VM_NOT_RUN;
        }
        if (o->commands && !pthread_create(&asker, NULL, ask, &listener)) pthread_detach(asker);
    }
    if (o->plain) {
        screen_config s = {.width = o->width, .height = o->height, .per_inch = o->per_inch ?: 110, .ecam = m->ecam, .bus = old_machine ? CHIP_BASE : 0, .map = screen_map};
        if (screen_start(&s) || plain_start(o->frame, o->picture)) return printf("error: no screen of %d x %d\n", o->width, o->height), VM_NOT_RUN;
    }
    if (o->graphics) {
        gfx_config g = {.card = {l->graphics[0].pa, l->graphics[0].len, l->graphics[0].irq}, .mapper = {l->graphics[1].pa, l->graphics[1].len, l->graphics[1].irq},
                        .ram = ram, .ram_pa = m->ram_base, .ram_len = m->ram_size, .width = o->width, .height = o->height, .per_inch = o->per_inch ?: 110, .interrupt = old_machine ? old_line : graphics_interrupt,
                        .picture = o->picture, .frame = o->frame, .pointer = o->pointer};
        double t = now_ms();
        if (gfx_start(&g)) return VM_NOT_RUN;
        printf("stage graphics_card_made_in %.2f\n", now_ms() - t);
    }
    clock_offset = mach_absolute_time();
    if (old_machine) old_start(m, clock_offset, uart_char);
    pthread_attr_t a;
    pthread_attr_init(&a);
    pthread_attr_set_qos_class_np(&a, QOS_CLASS_USER_INTERACTIVE, 0);
    for (int i = 0; i < m->cpus; i++) {
        cpus[i].id = i;
        pthread_create(&cpus[i].thread, &a, cpu_main, &cpus[i]);
    }
    for (int i = 0; i < m->cpus; i++)
        while (!atomic_load(&cpus[i].ready)) usleep(20);
    psci_on(0, l->entry_pa, l->bootargs_pa);
    pthread_t ahead;
    if (o->ahead_mb && m->cpus < MAX_CPUS && !pthread_create(&ahead, &a, look_ahead, NULL)) pthread_detach(ahead);
    if (getenv("UVM_PROFILE")) profile_us = atoi(getenv("UVM_PROFILE"));
    double end = o->serial ? INFINITY : now_ms() + o->seconds * 1000.0;
    while (!atomic_load(&stopping)) {
        dispatch_semaphore_wait(ended, dispatch_time(DISPATCH_TIME_NOW, (profile_us ? profile_us : o->serial ? 1000000 : o->sample_us ? o->sample_us : 5000) * 1000ll));
        double t = now_ms();
        if (t > end) stop("time limit");
        if (panic_ms && t > panic_ms + 3000) vm_stop(VM_CRASHED, "the guest's kernel panicked");
        if (user_ms && !o->serial && !o->vsock_dir && t > user_ms + o->after_user_ms) stop("reached the first program");
        if (o->sample_us || profile_us)
            for (int i = 0; i < m->cpus; i++)
                if (cpus[i].started) hv_vcpus_exit(&cpus[i].vcpu, 1);
    }
    for (int i = 0; i < m->cpus; i++) {
        while (!atomic_load(&cpus[i].finished)) {
            pthread_mutex_lock(&lock);
            pthread_cond_broadcast(&wake);
            pthread_mutex_unlock(&lock);
            if (old_machine) old_poke(i);
            hv_vcpus_exit(&cpus[i].vcpu, 1);
            usleep(2000);
        }
        pthread_join(cpus[i].thread, NULL);
    }
    double stopped = now_ms();
    if (line_len) uart_char('\n');
    if (o->graphics) gfx_finish();
    if (o->plain) plain_finish();
    if (profile_us) profile_say();
    if (o->serial) {
        fprintf(stderr, "stopped after %.0f ms: %s\n", stopped - process_start_ms, stop_reason);
        bool by_itself = stop_how == VM_RESTARTED || stop_how == VM_POWERED_OFF;
        if (by_itself || panic_ms) print_panic(stderr);
        return by_itself && print_panic(stdout) ? VM_CRASHED : stop_how;
    }

    printf("kernel uuid %s at %#llx, physical %#llx, memory starts at %#llx, entry %#llx\n", l->kernel_uuid, l->kc_va, l->kc_pa,
           l->virt_base, l->entry_pa);
    printf("stage kernel_entered %.2f\n", enter_ms - process_start_ms);
    if (first_text_ms) printf("stage first_console_text %.2f\n", first_text_ms - process_start_ms);
    printf("stopped after %.0f ms: %s\n", stopped - process_start_ms, stop_reason);
    if (stop_how == VM_RESTARTED || stop_how == VM_POWERED_OFF || panic_ms || !strcmp(stop_reason, "time limit")) print_panic(stdout);
    printf("exits device=%llu uart=%llu hypercall=%llu sysreg=%llu wait=%llu timer=%llu\n", n_mmio, n_uart, n_hvc,
           n_sysreg, n_wfx, n_vtimer);
    if (o->graphics || o->plain) printf("frames shown=%lu\n", o->plain ? plain_frames() : gfx_frames());
    printf("encryption device commands=%llu failed=%llu\n", aes.commands, aes.failures);
    printf("keys sites=%d mode=%s calls", l->nsites, o->shared_keys ? "shared" : "answered");
    for (int i = 0; i < 8; i++) printf(" %llu", n_keys[i]);
    printf("\n");
    for (int i = 0; i < 64 && regs_seen[i].n; i++) {
        uint32_t k = regs_seen[i].key;
        printf("register s%u_%u_c%u_c%u_%u used %llu times, first from %#llx, value %#llx\n", k >> 20 & 3, k >> 14 & 7, k >> 10 & 15,
               k >> 1 & 15, k >> 17 & 7, regs_seen[i].n, regs_seen[i].pc, regs_seen[i].value);
    }
    for (int i = 0; i < 64 && seen[i].page; i++)
        printf("device %#llx reads=%llu writes=%llu first=%#llx from %#llx value %#llx\n", seen[i].page, seen[i].reads, seen[i].writes,
               seen[i].first, seen[i].pc, seen[i].value);
    qsort(hist, sizeof hist / sizeof *hist, sizeof *hist, by_count);
    for (int i = 0; i < 25 && hist[i].n; i++)
        printf("time %5.1f%% %s\n", 100.0 * (double)hist[i].n / (double)n_samples, hist[i].name);
    for (uint32_t i = 0; i < KERNEL_PAGES; i++) kernel_pages[i].page = i;
    qsort(kernel_pages, KERNEL_PAGES, sizeof *kernel_pages, by_page_count);
    for (int i = 0; i < 25 && kernel_pages[i].n; i++)
        printf("time %5.1f%% at kernel+%#x\n", 100.0 * kernel_pages[i].n / (double)n_samples, kernel_pages[i].page << 12);
    fflush(stdout);
    return (o->vsock_dir ? answered_ms : user_ms) ? 0 : 1;
}

/* uvm-old-start KERNEL [options]: starts a kernel of macOS 11 for the A12Z, joined with its drivers, in a VM of 1 to 8 processors, with that chip's own interrupt controller and serial port, and prints what
 * it says. A try up to the kernel's first words, with a time limit: it needs no root, writes nothing, and the VM is gone when it ends. */
#include "chip.h"
#include "machine.h"
#include "port.h"
#include "pci.h"
#include "../src/decode.h"
#include <Hypervisor/Hypervisor.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define OK(e) do { hv_return_t r_ = (e); if (r_) { printf("error: %s: %#x\n", #e, (unsigned)r_); finish(12); } } while (0)
#define RAM_BASE 0x800000000ull
#define KERNEL_PAGES 4096

static _Thread_local hv_vcpu_t cpu;
static _Thread_local hv_vcpu_exit_t *left;
static _Thread_local int me;
static hv_vcpu_t all[CHIP_CPUS];
static atomic_uint running, poked, timers_due, stopped;
static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER; /* only one processor at a time is with a device, or is told about */
static chip *c;
static machine m = {.ram_base = RAM_BASE, .ram_size = 3ull << 30, .cpus = 1};
static boot_layout l;
static uint8_t *ram;
static uint64_t offset, exits, waits_for, timers, page_hits[KERNEL_PAGES + 1], samples;
static double started, first_word;
static atomic_bool over;
static char said[1 << 16];
static size_t said_length;

static double ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static _Noreturn void finish(int how) { fflush(stdout); _exit(how); }
static uint64_t now(void *with) { (void)with; return mach_absolute_time() - offset; }

static void print(void *with, uint8_t b) {
    (void)with;
    if (!first_word) first_word = ms(), printf("[first byte on the serial port after %.1f ms]\n", first_word - started);
    putchar(b);
    if (said_length < sizeof said - 1) said[said_length++] = (char)b;
}

static uint64_t get(unsigned r) { uint64_t v = 0; OK(hv_vcpu_get_reg(cpu, (hv_reg_t)r, &v)); return v; }
static void set(unsigned r, uint64_t v) { OK(hv_vcpu_set_reg(cpu, (hv_reg_t)r, v)); }
static uint64_t sys(hv_sys_reg_t r) { uint64_t v = 0; OK(hv_vcpu_get_sys_reg(cpu, r, &v)); return v; }

static void *ram_at(uint64_t pa, size_t n) { return pa >= m.ram_base && pa - m.ram_base <= m.ram_size - n ? ram + (pa - m.ram_base) : NULL; }

static uint64_t translate(uint64_t va) {
    if (!(sys(HV_SYS_REG_SCTLR_EL1) & 1)) return va;
    uint64_t tcr = sys(HV_SYS_REG_TCR_EL1);
    bool high = va >> 55 & 1;
    unsigned bits = 64 - (unsigned)((high ? tcr >> 16 : tcr) & 63), top = bits > 47 ? 47 : 36;
    uint64_t table = sys(high ? HV_SYS_REG_TTBR1_EL1 : HV_SYS_REG_TTBR0_EL1) & 0xfffffffffffe;
    va &= (1ull << bits) - 1;
    for (unsigned shift = top; ; shift -= 11) {
        uint64_t *e = ram_at((table & ~0x3fffull) + (va >> shift & 0x7ff) * 8, 8);
        if (!e || !(*e & 1)) return 0;
        if (shift == 14 || !(*e & 2)) return (*e & 0xffffffffc000 & ~((1ull << shift) - 1)) | (va & ((1ull << shift) - 1));
        table = *e & 0xffffffffc000;
    }
}

static const char *place_of(uint64_t pc) {
    static char s[4][160];
    static int i;
    char *t = s[i = (i + 1) % 4];
    if (pc >= m.ram_base && pc < m.ram_base + m.ram_size) snprintf(t, 160, "%#llx = start code +%#llx", (unsigned long long)pc, (unsigned long long)(pc - l.kc_pa));
    else if (pc >> 55 & 1) pc |= 0xffff800000000000ull, snprintf(t, 160, "%#llx = %s +%#llx", (unsigned long long)pc, boot_symbol(&l, pc) ?: "?", (unsigned long long)(pc - l.kc_va));
    else snprintf(t, 160, "%#llx", (unsigned long long)pc);
    return t;
}

/* A processor that waits for an interrupt sleeps here until something wakes it or its timer is due. */
static struct { pthread_mutex_t lock; pthread_cond_t wake; bool awake; } bed[CHIP_CPUS];

static void poke(int i) {
    pthread_mutex_lock(&bed[i].lock);
    bed[i].awake = true;
    pthread_cond_signal(&bed[i].wake);
    pthread_mutex_unlock(&bed[i].lock);
    hv_vcpus_exit(&all[i], 1);
}

static void sleep_until_poked(void) {
    uint64_t control = sys(HV_SYS_REG_CNTV_CTL_EL0), due = sys(HV_SYS_REG_CNTV_CVAL_EL0), t = now(NULL);
    double ns = (control & 3) != 1 ? 1e8 : due <= t ? 0 : (double)(due - t) * 1e9 / (double)m.timebase;
    if (ns > 1e8) ns = 1e8;
    struct timespec most = {0, (long)ns == 1000000000 ? 999999999 : (long)ns};
    pthread_mutex_lock(&bed[me].lock);
    if (ns >= 1000 && !bed[me].awake && !atomic_load(&over) && !chip_irq(c, me) && !chip_fiq(c, me)) pthread_cond_timedwait_relative_np(&bed[me].wake, &bed[me].lock, &most);
    bed[me].awake = false;
    pthread_mutex_unlock(&bed[me].lock);
}

static void poke_all(void) {
    for (int i = 0; i < c->cpus; i++) if (atomic_load(&running) >> i & 1) poke(i);
}

/* After an access to a device: other processors for which something waits now leave the VM, so that they get it. */
static void poke_others(void) {
    for (int i = 0; i < c->cpus; i++)
        if (i != me && atomic_load(&running) >> i & 1 && (chip_fiq(c, i) || chip_irq(c, i)) && !(atomic_fetch_or(&poked, 1u << i) >> i & 1)) poke(i);
}

static port *P;
static const char *sockets;
static void port_note(const char *what, uint32_t block, uint32_t at, uint32_t value) {
    static uint64_t last, again;
    static int left_ = 600;
    uint64_t this = (uint64_t)what[0] << 60 ^ (uint64_t)block << 48 ^ (uint64_t)at << 32 ^ value;
    if (this == last) { again++; return; }
    if (again && left_ > 0) printf("port: %llu times more\n", (unsigned long long)again);
    last = this, again = 0;
    if (left_-- > 0) printf("port: %.1f ms %s %u+%#x %#x at %s\n", ms() - started, what, block, at, value, place_of(get(HV_REG_PC)));
}
static void *port_ram(void *with, uint64_t pa, uint64_t n) { (void)with; return ram_at(pa, n); }
static void port_message(void *with, uint32_t message) {
    static uint32_t told;
    (void)with;
    if (message >= PORT_FIRST_MESSAGE) message -= PORT_FIRST_MESSAGE; /* the driver may count from the first interrupt line */
    if (message >= PORT_MESSAGES) return;
    if (!(told >> message & 1)) told |= 1u << message, printf("port: %.1f ms message %u for the first time\n", ms() - started, message);
    chip_pulse(c, PORT_FIRST_MESSAGE + message);
    poke_all();
}

static uint64_t access_device(uint64_t pc, uint64_t pa, unsigned size, bool write, uint64_t v) {
    if (P && port_access(P, pa - CHIP_BASE, size, write, &v)) return chip_line(c, PORT_LINE, port_line(P)), v;
    return chip_device(c, me, pc, pa - CHIP_BASE, size, write, v);
}

static void device(uint64_t esr, uint64_t pa) {
    uint64_t pc = get(HV_REG_PC);
    bool ours = pa - CHIP_BASE < CHIP_SIZE;
    if (!ours) printf("note an access to %#llx, where nothing is, at %s\n", (unsigned long long)pa, place_of(pc));
    if (esr >> 24 & 1) {
        unsigned size = 1u << (esr >> 22 & 3), r = esr >> 16 & 31;
        bool write = esr >> 6 & 1;
        uint64_t v = ours ? access_device(pc, pa, size, write, write && r < 31 ? get(r) : 0) : 0;
        if (!write) {
            if (size < 8) v &= (1ull << size * 8) - 1;
            if (esr >> 21 & 1) v = (uint64_t)((int64_t)(v << (64 - size * 8)) >> (64 - size * 8));
            if (!(esr >> 15 & 1)) v = (uint32_t)v;
            if (r < 31) set(r, v);
        }
    } else {
        access_t a;
        uint32_t *in = ram_at(translate(pc), 4);
        if (!in || !decode_access(*in, &a) || a.simd) {
            printf("note an access to %#llx that can't be decoded (%#x) at %s\n", (unsigned long long)pa, in ? *in : 0, place_of(pc));
        } else {
            for (unsigned i = 0; i < a.count; i++) {
                uint64_t v = access_device(pc, pa + i * a.size, a.size, !a.load, !a.load && a.rt[i] < 31 ? get(a.rt[i]) : 0);
                if (a.load && a.rt[i] < 31) set(a.rt[i], a.size == 8 ? v : v & ((1ull << a.size * 8) - 1));
            }
            if (a.writeback && a.rn < 31) set(a.rn, get(a.rn) + (uint64_t)a.offset);
        }
    }
    set(HV_REG_PC, pc + 4);
}

static void system_register(uint64_t esr) {
    unsigned r = esr >> 5 & 31;
    uint32_t which = CHIP_REG((uint32_t)(esr >> 20 & 3), (uint32_t)(esr >> 14 & 7), (uint32_t)(esr >> 10 & 15), (uint32_t)(esr >> 1 & 15), (uint32_t)(esr >> 17 & 7));
    bool read = esr & 1;
    uint64_t pc = get(HV_REG_PC), v = chip_register(c, me, pc, which, !read, !read && r < 31 ? get(r) : 0);
    if (which == CHIP_REG(3, 3, 14, 0, 1) || which == CHIP_REG(3, 3, 14, 0, 5)) v = now(NULL);
    if (read && r < 31) set(r, v);
    set(HV_REG_PC, pc + 4);
}

static void look_for(const char *words, size_t limit, int most) {
    size_t n = strlen(words);
    const uint8_t *from = ram, *end = ram + m.ram_size - n;
    while (most && from < end && (from = memchr(from, words[0], (size_t)(end - from)))) {
        if (memcmp(from, words, n)) { from++; continue; }
        printf("in memory at %#llx: ", (unsigned long long)(from - ram + m.ram_base));
        size_t k = 0;
        for (; k < limit && from[k] && (from[k] >= 32 || from[k] == '\n' || from[k] == '\t'); k++) putchar(from[k]);
        printf("\n");
        from += k ? k : 1, most--;
    }
}

static bool threads_too;

/* Every thread that has a stack: its calls, from the innermost out. */
static void thread_calls(void) {
    if (!threads_too) return;
    printf("threads:\n");
    int n = 0;
    for (uint64_t at = l.top_pa - m.ram_base; at + 16 <= m.ram_size && n < 120; at += 16) {
        uint64_t *f = (uint64_t *)(ram + at), first = f[1] | 0xffff800000000000ull;
        const uint32_t *call = f[0] || first >> 40 != 0xfffffe ? NULL : ram_at(translate(first - 4), 4);
        if (!call || (*call & 0xfefff400) != 0xd63f0000) continue;
        uint64_t page = at & ~0x3fffull, down[32], here = at;
        int k = 0;
        down[k++] = first;
        while (k < 32) {
            uint64_t q = page;
            for (; q < page + 0x4000; q += 16) {
                uint64_t *g = (uint64_t *)(ram + q);
                if (q != here && g[0] >> 40 == 0xfffffe && (g[1] | 0xffff800000000000ull) >> 40 == 0xfffffe && (g[0] & 0x3fff) == (here & 0x3fff) && translate(g[0]) == here + m.ram_base) break;
            }
            if (q == page + 0x4000) break;
            down[k++] = ((uint64_t *)(ram + q))[1] | 0xffff800000000000ull, here = q;
        }
        if (k < 2) continue;
        printf(" %d:", ++n);
        while (k--) {
            const char *name = strstr(place_of(down[k]), "= ");
            printf(" %s |", name ? name + (strncmp(name, "= com.apple.kernel ", 19) ? 12 : 19) : "?");
        }
        printf("\n");
    }
}

static bool profile;
static void profile_tell(void);

static void tell(const char *why) {
    static atomic_bool told;
    if (atomic_exchange(&told, true)) return;
    printf("\n[%s, %.1f ms after the start, %llu exits, %llu timers, %llu waits]\n", why, ms() - started, (unsigned long long)exits, (unsigned long long)timers, (unsigned long long)waits_for);
    printf("at %s, state %#llx, called from %s\n", place_of(get(HV_REG_PC)), (unsigned long long)get(HV_REG_CPSR), place_of(get(30)));
    printf("last exception: %#llx at %s, address %#llx, before it %#llx; vectors %s, SCTLR %#llx, TCR %#llx\n", (unsigned long long)sys(HV_SYS_REG_ESR_EL1), place_of(sys(HV_SYS_REG_ELR_EL1)),
           (unsigned long long)sys(HV_SYS_REG_FAR_EL1), (unsigned long long)sys(HV_SYS_REG_SPSR_EL1), place_of(sys(HV_SYS_REG_VBAR_EL1)), (unsigned long long)sys(HV_SYS_REG_SCTLR_EL1), (unsigned long long)sys(HV_SYS_REG_TCR_EL1));
    printf("registers:");
    for (unsigned i = 0; i < 31; i++) printf(" %u=%llx", i, (unsigned long long)get(i));
    printf("\ncalls:\n");
    uint64_t fp = get(29);
    for (int i = 0; i < 24 && fp; i++) {
        uint64_t *frame = ram_at(translate(fp), 16);
        if (!frame || !frame[1]) break;
        printf("  %s\n", place_of(frame[1]));
        fp = frame[0];
    }
    printf("timer: control %llu, due in %.3f ms\n", (unsigned long long)sys(HV_SYS_REG_CNTV_CTL_EL0), ((double)sys(HV_SYS_REG_CNTV_CVAL_EL0) - (double)now(NULL)) / 24000);
    thread_calls();
    if (profile) profile_tell();
    printf("time, by place in the kernel:");
    for (int k = 0; k < 12; k++) {
        int best = 0;
        for (int i = 1; i <= KERNEL_PAGES; i++) if (page_hits[i] > page_hits[best]) best = i;
        if (!page_hits[best]) break;
        double part = 100.0 * (double)page_hits[best] / (double)samples;
        if (best == KERNEL_PAGES) printf(" elsewhere %.0f%%", part); else printf(" +%#x %.0f%%", best << 12, part);
        page_hits[best] = 0;
    }
    printf("\nregisters that the kernel used and we answered:\n");
    for (int i = 0; i < CHIP_KEPT; i++) {
        chip_kept *k = &c->registers[me][i];
        if (k->reads || k->writes) printf("  S%llu_%llu_c%llu_c%llu_%llu read %u written %u last %#llx first at %s\n", (unsigned long long)(k->at >> 14), (unsigned long long)(k->at >> 11 & 7), (unsigned long long)(k->at >> 7 & 15),
                                          (unsigned long long)(k->at >> 3 & 15), (unsigned long long)(k->at & 7), k->reads, k->writes, (unsigned long long)k->value, place_of(k->pc));
    }
    printf("devices that we haven't got, and the interrupt controller:\n");
    for (int i = 0; i < CHIP_KEPT; i++) {
        chip_kept *k = &c->unknown[i];
        if (k->reads || k->writes) printf("  %#llx read %u written %u last %#llx first at %s\n", (unsigned long long)(CHIP_BASE + k->at), k->reads, k->writes, (unsigned long long)k->value, place_of(k->pc));
    }
    const char *state = strstr(said, "state");
    uint64_t at = state && (state = strstr(state, "0xffff")) ? strtoull(state, NULL, 16) : 0, *kept = at ? ram_at(translate(at + 8), 35 * 8) : NULL;
    if (kept) {
        printf("the first fault was at %s, called from %s, address %#llx, registers:", place_of(kept[32]), place_of(kept[30]), (unsigned long long)kept[34]);
        for (int i = 0; i < 32; i++) printf(" %d=%llx", i, (unsigned long long)kept[i]);
        printf("\n");
    }
    if (!strstr(said, "Darwin Kernel Version")) look_for("Darwin Kernel Version 20", 200, 3);
    look_for("panic(cpu 0", 1500, 2);
    bool pass = strstr(said, "Darwin Kernel Version") != NULL;
    printf("%s: the kernel %s its first words on the serial port\n", pass ? "PASS" : "NOT YET", pass ? "said" : "didn't say");
}

/* The first second of the first processor in parts of PART ms: how long it ran, how often it left the VM, where it mostly was. */
enum { PART = 10, PARTS = 100, SEEN = 32 };
static struct { uint64_t ran, exits; uint64_t at[SEEN]; } parts[PARTS + 1];
static void profile_sample(uint64_t pc) {
    unsigned n = (unsigned)((ms() - started) / PART);
    if (me || n >= PARTS) return;
    uint64_t ran = 0;
    hv_vcpu_get_exec_time(cpu, &ran);
    parts[n].ran = ran, parts[n].exits = exits;
    for (int i = 0; i < SEEN; i++) if (!parts[n].at[i]) { parts[n].at[i] = pc; break; }
}
static void profile_tell(void) {
    struct mach_timebase_info b;
    mach_timebase_info(&b);
    uint64_t ran = 0, left_ = 0;
    for (int n = 0; n < PARTS; n++) {
        if (!parts[n].ran) continue;
        printf("part %d ms: ran %.1f, exits %llu:", (n + 1) * PART, (double)(parts[n].ran - ran) * b.numer / b.denom / 1e6, (unsigned long long)(parts[n].exits - left_));
        ran = parts[n].ran, left_ = parts[n].exits;
        for (int i = 0; i < SEEN && parts[n].at[i]; i++) {
            const char *place = place_of(parts[n].at[i]), *name = strstr(place, "= ");
            if (name && !strncmp(name, "= com.apple.", 12)) name += 10;
            printf("%s%s", i ? " | " : " ", name ? name + 2 : place);
        }
        printf("\n");
    }
}

static void sample(void) {
    uint64_t pc = get(HV_REG_PC), at = pc >> 55 & 1 ? pc - l.kc_va : pc - l.kc_pa;
    if (profile) profile_sample(pc);
    samples++, page_hits[at >> 12 < KERNEL_PAGES ? at >> 12 : KERNEL_PAGES]++;
}

static double limit = 20;
static void *guard(void *arg) {
    (void)arg;
    double next = 0;
    while (ms() - started < limit * 1000) {
        usleep(200);
        unsigned due = atomic_load(&timers_due);
        for (int i = 0; due && i < c->cpus; i++) if (due >> i & 1) hv_vcpus_exit(&all[i], 1);
        if (ms() > next) poke_all(), next = ms() + (profile ? 1 : 10);
    }
    atomic_store(&over, true);
    for (int i = 0; i < 100; i++) poke_all(), usleep(100000);
    printf("error: the processor didn't stop\n");
    finish(14);
    return NULL;
}

/* What the kernel expects of a processor when it starts, at PC with X0. */
static void begin(uint64_t pc, uint64_t x0) {
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_MPIDR_EL1, 0x80000000 | old_affinity(me)));
    if (hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_MIDR_EL1, 0x611f0111)) printf("note the processor keeps its own name\n");
    uint64_t features;
    if (!hv_vcpu_get_sys_reg(cpu, HV_SYS_REG_ID_AA64PFR1_EL1, &features)) hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_ID_AA64PFR1_EL1, features & ~(0xfull << 24));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_SCTLR_EL1, 0x30d00800));
    OK(hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_CPACR_EL1, 3 << 20));
    OK(hv_vcpu_set_vtimer_offset(cpu, offset));
    for (unsigned i = 0; i < 31; i++) set(i, 0);
    set(HV_REG_PC, pc), set(0, x0), set(HV_REG_CPSR, 0x3c5);
    all[me] = cpu, atomic_fetch_or(&running, 1u << me);
}

/* The first processor to come here tells; the time's end comes to all, and each says where it is before the first one tells. */
static _Noreturn void the_end(const char *why) {
    pthread_mutex_lock(&one);
    tell(why);
    finish(strstr(said, "Darwin Kernel Version") ? 0 : 3);
}

static _Noreturn void time_is_up(void) {
    if (me) {
        pthread_mutex_lock(&one);
        printf("processor %d at %s, called from %s\n", me, place_of(get(HV_REG_PC)), place_of(get(30)));
        pthread_mutex_unlock(&one);
        atomic_fetch_or(&stopped, 1u << me);
        for (;;) pause();
    }
    for (int i = 0; i < 1000 && (atomic_load(&stopped) | 1) != atomic_load(&running); i++) usleep(1000);
    the_end("time is up");
}

static void *processor(void *number);

static void signalled(void *with, int from, uint32_t at, uint32_t value) {
    static int told;
    (void)with;
    if (m.cpus > 1 && told++ < 40) printf("[signal %#x by register %#x from processor %d, %.1f ms]\n", value, at, from, ms() - started);
}

/* The kernel asked for a processor: it starts where the first page of the kernel's start code has the code for that, as on the chip. */
static void start_processors(void) {
    static unsigned started_;
    unsigned todo = c->power & ~(started_ | 1);
    started_ |= todo;
    for (int i = 1; i < c->cpus; i++) {
        pthread_t t;
        if (todo >> i & 1) pthread_create(&t, NULL, processor, (void *)(intptr_t)i), pthread_detach(t);
    }
}

#define with_devices(what) (pthread_mutex_lock(&one), what, poke_others(), start_processors(), pthread_mutex_unlock(&one))

static _Noreturn void run(void) {
    unsigned bit = 1u << me;
    uint64_t stuck_at = 0, stuck = 0;
    for (;; exits++) {
        if (atomic_load(&over)) time_is_up();
        atomic_fetch_and(&poked, ~bit);
        if (atomic_load(&timers_due) & bit) {
            if ((sys(HV_SYS_REG_CNTV_CTL_EL0) & 3) == 1 && sys(HV_SYS_REG_CNTV_CVAL_EL0) <= now(NULL)) OK(hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_FIQ, true));
            else atomic_fetch_and(&timers_due, ~bit), hv_vcpu_set_vtimer_mask(cpu, false);
        }
        if (chip_fiq(c, me)) OK(hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_FIQ, true));
        if (chip_irq(c, me)) OK(hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_IRQ, true));
        hv_return_t ran = hv_vcpu_run(cpu);
        if (ran) printf("error: hv_vcpu_run: %#x\n", (unsigned)ran), tell("the hypervisor refused to go on"), finish(12);
        if (left->reason == HV_EXIT_REASON_CANCELED) {
            sample();
            uint64_t pc = get(HV_REG_PC);
            uint32_t *in = ram_at(translate(pc), 4);
            stuck = pc == stuck_at && in && *in == 0x14000000 ? stuck + 1 : 0, stuck_at = pc;
            if (stuck > 50) the_end("the kernel stopped itself: an endless loop of one instruction");
            continue;
        }
        if (left->reason == HV_EXIT_REASON_VTIMER_ACTIVATED) { timers++, atomic_fetch_or(&timers_due, bit); continue; }
        uint64_t esr = left->exception.syndrome;
        switch (left->reason == HV_EXIT_REASON_EXCEPTION ? esr >> 26 & 63 : 64) {
        case 0x01:
            waits_for++;
            set(HV_REG_PC, get(HV_REG_PC) + 4);
            if (!(esr & 1) && !(atomic_load(&timers_due) & bit)) sleep_until_poked();
            break;
        case 0x16: case 0x17:
            printf("note a call to the hypervisor, %#llx, x0 %#llx, at %s\n", (unsigned long long)esr, (unsigned long long)get(0), place_of(get(HV_REG_PC)));
            if ((esr >> 26 & 63) == 0x17) set(HV_REG_PC, get(HV_REG_PC) + 4);
            set(0, ~0ull);
            break;
        case 0x18: with_devices(system_register(esr)); break;
        case 0x24: with_devices(device(esr, left->exception.physical_address)); break;
        default:
            printf("error: reason %u, exception %#llx, address %#llx, %#llx\n", left->reason, (unsigned long long)esr, (unsigned long long)left->exception.virtual_address, (unsigned long long)left->exception.physical_address);
            tell("an exit that we don't know"), finish(12);
        }
    }
}

static void *processor(void *number) {
    me = (int)(intptr_t)number;
    OK(hv_vcpu_create(&cpu, &left, NULL));
    begin(l.entry_pa & ~0xfffull, 0);
    printf("[processor %d starts, %.1f ms]\n", me, ms() - started);
    run();
}

static blob map(const char *path) {
    struct stat st;
    int fd = open(path, O_RDONLY);
    if (fd < 0 || fstat(fd, &st)) return (blob){NULL, 0};
    void *p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    return p == MAP_FAILED ? (blob){NULL, 0} : (blob){p, (size_t)st.st_size};
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    char args[600] = "-restore -noprogress -nobsdmgroot -v serial=3 debug=0x8 keepsyms=1 wdt=-1";
    boot_inputs in = {.machine_id = 0x7576, .sip_flags = 0x7f, .bootargs = args};
    int how, stop_at = 0;
    while ((how = getopt(argc, argv, "qTwp:k:c:s:m:a:r:t:v:x")) != -1) {
        switch (how) {
        case 'q': snprintf(args, sizeof args, "-restore -noprogress -nobsdmgroot wdt=-1"); break;
        case 'T': profile = true; break;
        case 'w': threads_too = true; break;
        case 'p': sockets = optarg, old_port = true; break;
        case 'k': old_clocks = atoi(optarg); break;
        case 'c': m.cpus = atoi(optarg); break;
        case 's': limit = atof(optarg); break;
        case 'm': m.ram_size = strtoull(optarg, NULL, 0) << 20; break;
        case 'a': snprintf(args + strlen(args), sizeof args - strlen(args), " %s", optarg); break;
        case 'r': in.ramdisk = map(optarg); break;
        case 't': in.trustcache = map(optarg); break;
        case 'v': in.tree_values = optarg; break;
        case 'x': stop_at = 1; break;
        default: return 64;
        }
    }
    if (optind >= argc) return fprintf(stderr, "usage: uvm-old-start [-q] [-c processors] [-s seconds] [-m MB] [-a \"arguments\"] [-r recovery disk -t its trust cache] [-v \"node/property=number\"] KERNEL\n"), 64;
    if (limit > 120) limit = 120;
    if (m.cpus < 1 || m.cpus > CHIP_CPUS) m.cpus = 1;
    snprintf(args + strlen(args), sizeof args - strlen(args), " cpus=%d", m.cpus);
    if (m.ram_size > 6ull << 30) m.ram_size = 6ull << 30;
    in.kernel = map(argv[optind]);
    ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    c = calloc(1, sizeof *c);
    if (!in.kernel.data || ram == MAP_FAILED || !c) return fprintf(stderr, "error: the kernel can't be read, or there is no memory\n"), 1;
    for (size_t i = 0; i < sizeof in.seed; i++) in.seed[i] = (uint8_t)(i * 167 + 13);

    hv_vm_config_t config = hv_vm_config_create();
    uint32_t bits = 0;
    OK(hv_vm_config_get_max_ipa_size(&bits));
    OK(hv_vm_config_set_ipa_size(config, bits));
    OK(hv_vm_create(config));
    OK(hv_vm_map(ram, m.ram_base, m.ram_size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    OK(hv_vcpu_create(&cpu, &left, NULL));
    const uint32_t rate[] = {0xd53be000, 0xd40000e2};
    memcpy(ram, rate, sizeof rate);
    __builtin___clear_cache((char *)ram, (char *)ram + 16384);
    set(HV_REG_PC, m.ram_base), set(HV_REG_CPSR, 0x3c5);
    OK(hv_vcpu_run(cpu));
    m.timebase = get(0);
    memset(ram, 0, sizeof rate);

    old_spare = spare_register();
    uint64_t listed = 0;
    hv_vcpu_config_get_feature_reg(hv_vcpu_config_create(), HV_FEATURE_REG_ID_AA64PFR0_EL1, &listed);
    if (listed != sys(HV_SYS_REG_ID_AA64PFR0_EL1)) printf("note the processor is listed with %#llx and says %#llx\n", (unsigned long long)listed, (unsigned long long)sys(HV_SYS_REG_ID_AA64PFR0_EL1));
    uint64_t readonly[2];
    if (old_place(&m, &in, ram, &l, readonly)) return printf("error: %s\n", l.error), 1;
    int expected = l.nssbs, changed = without_ssbs(ram, &l);
    c->now = now, c->print = print, c->signalled = signalled;
    if (sockets) {
        P = calloc(1, sizeof *P), P->behind = pci_access, P->note = port_note;
        port_start(P);
        pci_config bus = {.ecam = PORT_INNER_SPACE, .ecam_size = 0x10000000, .mem = PORT_MEMORY, .mem_size = PORT_MEMORY_SIZE, .msi_frame = PORT_FRAME, .msi_base_spi = -32u, .msi_spis = PORT_FIRST_MESSAGE + PORT_MESSAGES,
                          .ram = port_ram, .interrupt = port_message};
        if (pci_start(&bus, 3, sockets)) return printf("error: the devices can't be made in %s\n", sockets), 1;
    }
    chip_start(c, m.cpus, readonly[0], readonly[1], m.ram_base);
    for (int i = 0; i < CHIP_CPUS; i++) pthread_mutex_init(&bed[i].lock, NULL), pthread_cond_init(&bed[i].wake, NULL);
    printf("kernel of Darwin %d, %d parts, %.1f MB at %#llx = %#llx, tree at %#llx, %llu MB of memory, clock %llu Hz, start at %s; newer processors lack a bit: %d of %d places changed; waits for a clock chip cut: %d, uses of a register moved: %d\narguments: %s\n", l.darwin, l.nkexts,
           (double)l.kc_size / 1e6, (unsigned long long)l.kc_pa, (unsigned long long)l.kc_va, (unsigned long long)l.dt_pa, (unsigned long long)(m.ram_size >> 20), (unsigned long long)m.timebase, place_of(l.entry_pa), changed, expected, old_clock_waits, old_moved_register, args);
    __builtin___clear_cache((char *)ram, (char *)ram + (l.top_pa - m.ram_base));

    offset = mach_absolute_time();
    begin(l.entry_pa, l.bootargs_pa);
    if (stop_at) return printf("placed, not started\n"), 0;
    started = ms();
    pthread_t t;
    pthread_create(&t, NULL, guard, NULL);
    run();
}

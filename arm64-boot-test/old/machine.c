#include "machine.h"
#include "../pci/pci.h"
#include "../src/hv.h"
#include "chip.h"
#include "place.h"
#include "port.h"
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static chip *c;
static port P;
static uint64_t clock_offset, clock_rate;
static void (*say)(char);
static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER, guard_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t guard_wake = PTHREAD_COND_INITIALIZER;
static struct { hv_vcpu_t cpu; pthread_mutex_t lock; pthread_cond_t wake; bool awake; } bed[CHIP_CPUS];
static atomic_uint made, poked, timers_due;
static unsigned started = 1;

static uint64_t now(void *with) { (void)with; return mach_absolute_time() - clock_offset; }
static void print(void *with, uint8_t b) { (void)with; say((char)b); }

void old_defaults(machine *m) {
    m->ram_base = 0x800000000;
    m->gicd = m->gicr = m->uart = m->rtc = 0;
    m->gicd_size = m->gicr_size = 0;
    if (m->cpus > CHIP_CPUS) m->cpus = CHIP_CPUS;
    old_clocks = 1, old_spare = spare_register();
}

void old_pci(machine *m) {
    m->ecam = PORT_INNER_SPACE, m->ecam_size = 0x10000000;
    m->pci_mem = PORT_MEMORY, m->pci_mem_size = PORT_MEMORY_SIZE;
    m->msi_frame = PORT_FRAME;
    old_port = true;
}

void old_poke(int i) {
    if (!(atomic_load(&made) >> i & 1)) return;
    pthread_mutex_lock(&bed[i].lock);
    bed[i].awake = true;
    pthread_cond_signal(&bed[i].wake);
    pthread_mutex_unlock(&bed[i].lock);
    hv_vcpus_exit(&bed[i].cpu, 1);
}

/* While a timer's interrupt is being served nothing says when the kernel has set the timer anew, so its processor is asked every 200 us until then. */
static void *guard(void *arg) {
    (void)arg;
    for (;;) {
        pthread_mutex_lock(&guard_lock);
        while (!atomic_load(&timers_due)) pthread_cond_wait(&guard_wake, &guard_lock);
        pthread_mutex_unlock(&guard_lock);
        usleep(200);
        unsigned due = atomic_load(&timers_due);
        for (int i = 0; i < c->cpus; i++) if (due >> i & 1) hv_vcpus_exit(&bed[i].cpu, 1);
    }
    return NULL;
}

void old_start(const machine *m, uint64_t offset, void (*to)(char)) {
    c = calloc(1, sizeof *c);
    clock_offset = offset, clock_rate = m->timebase, say = to;
    c->now = now, c->print = print;
    P.behind = vm_bus;
    port_start(&P);
    chip_start(c, m->cpus, old_readonly[0], old_readonly[1], m->ram_base);
    for (int i = 0; i < CHIP_CPUS; i++) pthread_mutex_init(&bed[i].lock, NULL), pthread_cond_init(&bed[i].wake, NULL);
    pthread_t t;
    if (!pthread_create(&t, NULL, guard, NULL)) pthread_detach(t);
}

void old_new_processor(int id, hv_vcpu_t cpu) {
    hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_MPIDR_EL1, 0x80000000 | old_affinity(id));
    hv_vcpu_set_sys_reg(cpu, HV_SYS_REG_MIDR_EL1, 0x611f0111);
    bed[id].cpu = cpu;
    atomic_fetch_or(&made, 1u << id);
}

static uint64_t sys(int id, hv_sys_reg_t r) { uint64_t v = 0; hv_vcpu_get_sys_reg(bed[id].cpu, r, &v); return v; }

void old_before(int id) {
    unsigned bit = 1u << id;
    hv_vcpu_t cpu = bed[id].cpu;
    atomic_fetch_and(&poked, ~bit);
    if (atomic_load(&timers_due) & bit) {
        if ((sys(id, HV_SYS_REG_CNTV_CTL_EL0) & 3) == 1 && sys(id, HV_SYS_REG_CNTV_CVAL_EL0) <= now(NULL)) hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_FIQ, true);
        else atomic_fetch_and(&timers_due, ~bit), hv_vcpu_set_vtimer_mask(cpu, false);
    }
    if (chip_fiq(c, id)) hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_FIQ, true);
    if (chip_irq(c, id)) hv_vcpu_set_pending_interrupt(cpu, HV_INTERRUPT_TYPE_IRQ, true);
}

void old_timer(int id) {
    pthread_mutex_lock(&guard_lock);
    atomic_fetch_or(&timers_due, 1u << id);
    pthread_cond_signal(&guard_wake);
    pthread_mutex_unlock(&guard_lock);
}

void old_sleep(int id) {
    if (atomic_load(&timers_due) >> id & 1) return;
    uint64_t control = sys(id, HV_SYS_REG_CNTV_CTL_EL0), due = sys(id, HV_SYS_REG_CNTV_CVAL_EL0), t = now(NULL);
    double ns = (control & 3) != 1 ? 1e8 : due <= t ? 0 : (double)(due - t) * 1e9 / (double)clock_rate;
    struct timespec most = {0, ns > 1e8 ? 100000000 : (long)ns};
    pthread_mutex_lock(&bed[id].lock);
    if (ns >= 1000 && !bed[id].awake && !chip_irq(c, id) && !chip_fiq(c, id)) pthread_cond_timedwait_relative_np(&bed[id].wake, &bed[id].lock, &most);
    bed[id].awake = false;
    pthread_mutex_unlock(&bed[id].lock);
}

/* After an access to a device: other processors for which something waits now leave the guest, so that they get it. */
static void poke_others(int id) {
    for (int i = 0; i < c->cpus; i++)
        if (i != id && (chip_fiq(c, i) || chip_irq(c, i)) && !(atomic_fetch_or(&poked, 1u << i) >> i & 1)) old_poke(i);
}

bool old_access(int id, uint64_t pc, uint64_t pa, unsigned size, bool write, uint64_t *value, unsigned *starts) {
    uint64_t at = pa - CHIP_BASE;
    *starts = 0;
    if (at >= CHIP_SIZE) return false;
    pthread_mutex_lock(&one);
    if (port_access(&P, at, size, write, value)) chip_line(c, PORT_LINE, port_line(&P));
    else *value = chip_device(c, id, pc, at, size, write, *value);
    poke_others(id);
    *starts = c->power & ~started, started |= c->power;
    pthread_mutex_unlock(&one);
    return true;
}

uint64_t old_register(int id, uint64_t pc, uint64_t esr, uint64_t value) {
    uint32_t which = CHIP_REG((uint32_t)(esr >> 20 & 3), (uint32_t)(esr >> 14 & 7), (uint32_t)(esr >> 10 & 15), (uint32_t)(esr >> 1 & 15), (uint32_t)(esr >> 17 & 7));
    if (which == CHIP_REG(3, 3, 14, 0, 1) || which == CHIP_REG(3, 3, 14, 0, 5)) return now(NULL);
    pthread_mutex_lock(&one);
    uint64_t v = chip_register(c, id, pc, which, !(esr & 1), value);
    if (!(esr & 1)) poke_others(id);
    pthread_mutex_unlock(&one);
    return v;
}

void old_line(void *with, uint32_t line) {
    (void)with;
    chip_pulse(c, line);
    for (int i = 0; i < c->cpus; i++) if (chip_irq(c, i)) old_poke(i);
}

void old_message(void *with, uint32_t number) {
    if (number >= PORT_FIRST_MESSAGE) number -= PORT_FIRST_MESSAGE; /* the driver may count from the first interrupt line */
    if (number < PORT_MESSAGES) old_line(with, PORT_FIRST_MESSAGE + number);
}

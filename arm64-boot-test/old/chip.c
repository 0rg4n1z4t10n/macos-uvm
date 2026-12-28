#include "chip.h"
#include <string.h>

enum { AIC_INFO = 4, AIC_CONFIG = 0x10, AIC_WHOAMI = 0x2000, AIC_EVENT = 0x2004, AIC_IPI_SEND = 0x2008, AIC_IPI_ACK = 0x200c, AIC_IPI_MASK = 0x2024, AIC_IPI_UNMASK = 0x2028, AIC_IPI_LATER = 0x202c,
       AIC_TARGET = 0x3000, AIC_SOFT_SET = 0x4000, AIC_SOFT_CLEAR = 0x4080, AIC_MASK = 0x4100, AIC_UNMASK = 0x4180, AIC_STATE = 0x4200, AIC_EACH = 0x5000 };
enum { OTHERS_IPI = 1u, OWN_IPI = 1u << 31 };
enum { UART_CONTROL = 1, UART_STATE = 4, UART_ERRORS = 5, UART_FIFO = 6, UART_MODEM = 7, UART_SEND = 8, UART_RECEIVE = 9 };
#define APCTL CHIP_REG(3, 4, 15, 0, 4)
#define IPI_LOCAL CHIP_REG(3, 5, 15, 0, 0)
#define IPI_GLOBAL CHIP_REG(3, 5, 15, 0, 1)
#define IPI_STATE CHIP_REG(3, 5, 15, 1, 1)

void chip_start(chip *c, int cpus, uint64_t from, uint64_t to, uint64_t ram) {
    c->cpus = cpus;
    memset(c->mask, 0xff, sizeof c->mask);
    c->power = 1;
    for (int i = 0; i < CHIP_CPUS; i++) c->mpidr[i] = old_affinity(i), c->ipi_mask[i] = OTHERS_IPI | OWN_IPI;
    c->lock_first = (uint32_t)((from - ram) >> 14), c->lock_last = (uint32_t)((to - 1 - ram) >> 14);
}

static chip_kept *keep(chip_kept *k, uint64_t at, uint64_t pc) {
    for (unsigned i = 0, h = (unsigned)(at * 0x9e3779b97f4a7c15ull >> 54); i < CHIP_KEPT; i++, h = (h + 1) % CHIP_KEPT) {
        if (!k[h].reads && !k[h].writes) k[h].at = at, k[h].pc = pc;
        if (k[h].at == at) return &k[h];
    }
    return NULL;
}

static uint64_t kept(chip_kept *k, bool write, uint64_t v) {
    if (!k) return 0;
    if (write) k->value = v, k->writes++; else k->reads++;
    return k->value;
}

static uint32_t waits(const chip *c, unsigned word) { return (c->line[word] | c->soft[word] | __atomic_load_n(&c->pulse[word], __ATOMIC_SEQ_CST)) & ~c->mask[word]; }

static uint32_t event(chip *c, int cpu) {
    uint32_t p = c->ipi[cpu] & ~c->ipi_mask[cpu];
    if (p) {
        uint32_t one = p & OTHERS_IPI ? OTHERS_IPI : OWN_IPI;
        c->ipi_mask[cpu] |= one;
        return 4u << 16 | (one == OTHERS_IPI ? 1 : 2);
    }
    for (unsigned w = 0; w < CHIP_LINES / 32; w++) {
        for (uint32_t b = waits(c, w); b; b &= b - 1) {
            unsigned n = w * 32 + (unsigned)__builtin_ctz(b);
            if (!(c->target[n] >> cpu & 1)) continue;
            c->mask[w] |= 1u << n % 32;
            __atomic_and_fetch(&c->pulse[w], ~(1u << n % 32), __ATOMIC_SEQ_CST);
            return 1u << 16 | n;
        }
    }
    return 0;
}

static uint32_t aic(chip *c, int cpu, uint32_t at, bool write, uint32_t v) {
    if (at >= AIC_EACH && at < AIC_EACH + 0x80u * CHIP_CPUS) cpu = (int)(at - AIC_EACH) / 0x80, at = AIC_WHOAMI + at % 0x80;
    if (cpu >= c->cpus) return 0;
    if (at >= AIC_TARGET && at < AIC_TARGET + 4 * CHIP_LINES) {
        uint32_t *t = &c->target[(at - AIC_TARGET) / 4];
        return write ? *t = v : *t;
    }
    if (at >= AIC_SOFT_SET && at < AIC_STATE + 0x80) {
        unsigned w = at % 0x80 / 4;
        if (w >= CHIP_LINES / 32) return 0;
        switch (at & ~0x7fu) {
        case AIC_SOFT_SET:
            if (write && c->signalled) c->signalled(c->with, cpu, at, v);
            if (write && w == CHIP_CORE_LINE / 32) c->power |= v & ((1u << c->cpus) - 1);
            else if (write) c->soft[w] |= v;
            return c->soft[w];
        case AIC_SOFT_CLEAR: if (write) c->soft[w] &= ~v; return c->soft[w];
        case AIC_MASK: if (write) c->mask[w] |= v; return c->mask[w];
        case AIC_UNMASK: if (write) c->mask[w] &= ~v; return c->mask[w];
        case AIC_STATE: return c->line[w];
        }
    }
    switch (at) {
    case AIC_INFO: return CHIP_LINES;
    case AIC_CONFIG: return write ? c->config = v : c->config;
    case AIC_WHOAMI: return (uint32_t)cpu;
    case AIC_EVENT: return write ? 0 : event(c, cpu);
    case AIC_IPI_LATER:
    case AIC_IPI_SEND:
        if (write && c->signalled) c->signalled(c->with, cpu, at, v);
        for (int i = 0; write && i < c->cpus; i++) if (v >> i & 1) c->ipi[i] |= OTHERS_IPI;
        if (write && v & OWN_IPI) c->ipi[cpu] |= OWN_IPI;
        return 0;
    case AIC_IPI_ACK: if (write) c->ipi[cpu] &= ~v; return c->ipi[cpu];
    case AIC_IPI_MASK: if (write) c->ipi_mask[cpu] |= v; return c->ipi_mask[cpu];
    case AIC_IPI_UNMASK: if (write) c->ipi_mask[cpu] &= ~v; return c->ipi_mask[cpu];
    }
    return 0;
}

static uint32_t uart(chip *c, uint32_t at, bool write, uint32_t v) {
    unsigned r = at / 4, waiting = (c->typed_to - c->typed_from) % sizeof c->typed;
    if (r >= sizeof c->uart / sizeof *c->uart) return 0;
    if (write) {
        if (r == UART_SEND) c->print(c->with, (uint8_t)v);
        else if (r != UART_STATE) c->uart[r] = v;
        return 0;
    }
    switch (r) {
    case UART_STATE: return 6 | (waiting ? 1 : 0);
    case UART_ERRORS: return 0;
    case UART_FIFO: return waiting > 15 ? 1u << 8 : waiting;
    case UART_MODEM: return 1;
    case UART_RECEIVE: return waiting ? c->typed[c->typed_from++ % sizeof c->typed] : 0;
    }
    return c->uart[r];
}

static uint32_t pin(chip *c, uint32_t at, bool write, uint32_t v) {
    if (at / 4 >= CHIP_PIN_COUNT) return 0;
    if (!write) return c->pin[at / 4];
    return c->pin[at / 4] = v;
}

static uint32_t lock(chip *c, uint32_t at, bool write, uint32_t v) {
    switch (at) {
    case LOCK_FIRST: return c->lock_first;
    case LOCK_LAST: return c->lock_last;
    case LOCK_WRITES: return write ? c->lock_writes = v : c->lock_writes;
    case LOCK_LOCK: return write ? c->lock |= v : c->lock;
    }
    return 0;
}

static uint32_t word(chip *c, int cpu, uint64_t pc, uint32_t at, bool write, uint32_t v) {
    if (at < CHIP_LOCK + 0x4000) return lock(c, at - CHIP_LOCK, write, v);
    if (at - CHIP_UART < 0x4000) return uart(c, at - CHIP_UART, write, v);
    if (at - CHIP_PINS < 0x4000) return pin(c, at - CHIP_PINS, write, v);
    if (at - CHIP_AIC < CHIP_AIC_SIZE) {
        uint32_t got = aic(c, cpu, at - CHIP_AIC, write, v);
        chip_kept *k = keep(c->unknown, at, pc);
        if (k) write ? k->writes++ : k->reads++, k->value = write ? v : got;
        return got;
    }
    if ((at & ~8u) == CHIP_CLOCK + 0x20) return (uint32_t)(c->now(c->with) >> (at & 8 ? 32 : 0));
    return (uint32_t)kept(keep(c->unknown, at, pc), write, v);
}

uint64_t chip_device(chip *c, int cpu, uint64_t pc, uint64_t at, unsigned size, bool write, uint64_t v) {
    uint32_t to = (uint32_t)at & ~3u;
    if (size == 8) return word(c, cpu, pc, to, write, (uint32_t)v) | (uint64_t)word(c, cpu, pc, to + 4, write, (uint32_t)(v >> 32)) << 32;
    unsigned shift = ((unsigned)at & 3) * 8;
    return word(c, cpu, pc, to, write, (uint32_t)v << shift) >> shift;
}

static void send_fast(chip *c, uint32_t affinity, uint64_t v) {
    for (int i = 0; i < c->cpus; i++)
        if (c->mpidr[i] == affinity) c->fast_ipi[i] = (v >> 28 & 3) != 1;
}

uint64_t chip_register(chip *c, int cpu, uint64_t pc, uint32_t which, bool write, uint64_t v) {
    uint64_t now = kept(keep(c->registers[cpu], which, pc), write, v);
    switch (which) {
    case APCTL: return now | 2; /* the key that a real chip mixes into all others is there */
    case IPI_LOCAL: if (write) send_fast(c, (c->mpidr[cpu] & 0xff00) | (v & 0xff), v); return 0;
    case IPI_GLOBAL: if (write) send_fast(c, (uint32_t)(v >> 8 & 0xff00) | (v & 0xff), v); return 0;
    case IPI_STATE: if (write && v & 1) c->fast_ipi[cpu] = false; return c->fast_ipi[cpu];
    }
    return now;
}

void chip_line(chip *c, unsigned n, bool up) {
    if (up) c->line[n / 32] |= 1u << n % 32; else c->line[n / 32] &= ~(1u << n % 32);
}

void chip_type(chip *c, uint8_t key) {
    if ((c->typed_to - c->typed_from) % sizeof c->typed < sizeof c->typed - 1) c->typed[c->typed_to++ % sizeof c->typed] = key;
}

bool chip_irq(const chip *c, int cpu) {
    if (c->ipi[cpu] & ~c->ipi_mask[cpu]) return true;
    for (unsigned w = 0; w < CHIP_LINES / 32; w++)
        for (uint32_t b = waits(c, w); b; b &= b - 1)
            if (c->target[w * 32 + (unsigned)__builtin_ctz(b)] >> cpu & 1) return true;
    return false;
}

void chip_pulse(chip *c, unsigned line) { if (line < CHIP_LINES) __atomic_or_fetch(&c->pulse[line / 32], 1u << line % 32, __ATOMIC_SEQ_CST); }

bool chip_fiq(const chip *c, int cpu) { return c->fast_ipi[cpu]; }

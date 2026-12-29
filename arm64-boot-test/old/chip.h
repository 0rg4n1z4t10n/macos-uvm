#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The parts of Apple's A12Z that the kernel of macOS 11.0 to 11.2 for it can't do without: its interrupt controller (AIC), a serial port, the lock of the memory controller, and the registers of its processors. */

#define CHIP_BASE 0x200000000ull
#define CHIP_SIZE 0x100000000ull
#define CHIP_LOCK 0x00000000u
#define CHIP_UART 0x35200000u
#define CHIP_AIC 0x3b100000u
#define CHIP_AIC_SIZE 0x8000u
#define CHIP_CLOCK 0x3b108000u
#define CHIP_PINS 0x35100000u
#define CHIP_PIN_COUNT 32
/* The virtual graphics card and its surface mapper, as in Apple's machine for VMs, at a place that the A12Z leaves free. */
#define CHIP_CARD 0x50000000u
#define CHIP_CARD_SIZE 0x10000u
#define CHIP_CARD_LINE 0x1a0u /* the mapper's is the next */
#define CHIP_UART_LINE 0x1b3u
#define CHIP_CPUS 8
#define CHIP_LINES 576
#define CHIP_CORE_LINE 544 /* this line + N, raised by software, starts processor N and does nothing else */
#define CHIP_KEPT 1024

/* The memory controller's registers, at places of our own: the device tree tells the kernel where each one is. */
enum { LOCK_FIRST = 0x10, LOCK_LAST = 0x14, LOCK_CACHE = 0x18, LOCK_WRITES = 0x1c, LOCK_LOCK = 0x20 };

/* op0, op1, CRn, CRm and op2 of a system register, as in the instruction. */
#define CHIP_REG(op0, op1, crn, crm, op2) ((op0) << 14 | (op1) << 11 | (crn) << 7 | (crm) << 3 | (op2))
#define HOST_TIME CHIP_REG(3, 7, 15, 15, 6) /* ours: the host's time in nanoseconds since 1970 */

typedef struct { uint64_t at, value, pc; uint32_t reads, writes; } chip_kept;

typedef struct chip {
    int cpus;
    uint32_t mpidr[CHIP_CPUS]; /* affinity 0 and 1 */
    void (*signalled)(void *, int cpu, uint32_t at, uint32_t value); /* may be left out */
    uint64_t (*now)(void *);   /* the guest's clock */
    void (*print)(void *, uint8_t);
    void *with;

    uint32_t lock_first, lock_last, lock_writes, lock;

    uint32_t config, target[CHIP_LINES], soft[CHIP_LINES / 32], mask[CHIP_LINES / 32], line[CHIP_LINES / 32], pulse[CHIP_LINES / 32];
    uint32_t ipi[CHIP_CPUS], ipi_mask[CHIP_CPUS];

    uint32_t pin[CHIP_PIN_COUNT], power; /* the processors that run, a bit each */

    uint32_t uart[12];
    uint8_t typed[256];
    unsigned typed_from, typed_to;

    bool fast_ipi[CHIP_CPUS];
    chip_kept registers[CHIP_CPUS][CHIP_KEPT], unknown[CHIP_KEPT];
} chip;

/* Processors 0 to 3 are the first cluster, 4 to 7 the second. */
static inline uint32_t old_affinity(int cpu) { return cpu < 4 ? (uint32_t)cpu : 0x100u | (uint32_t)(cpu - 4); }

void chip_start(chip *c, int cpus, uint64_t readonly_from, uint64_t readonly_to, uint64_t ram_base);
/* An access to a device's register, whose 1, 2, 4 or 8 bytes are at AT, counted from CHIP_BASE. */
uint64_t chip_device(chip *c, int cpu, uint64_t pc, uint64_t at, unsigned size, bool write, uint64_t value);
/* An access to a system register that the machine hasn't got. */
uint64_t chip_register(chip *c, int cpu, uint64_t pc, uint32_t which, bool write, uint64_t value);
void chip_line(chip *c, unsigned line, bool up);
void chip_type(chip *c, uint8_t key);
/* Does something wait for this processor, as an IRQ or as an FIQ? The architecture's timer, also an FIQ, isn't counted. */
bool chip_irq(const chip *c, int cpu);
/* An interrupt that a device raises once, as a message; from any thread. */
void chip_pulse(chip *c, unsigned line);
bool chip_fiq(const chip *c, int cpu);

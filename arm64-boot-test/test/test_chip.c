#include "../old/chip.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char said[64];
static unsigned length;
static void print(void *with, uint8_t b) { (void)with; said[length++] = (char)b; }
static uint64_t now(void *with) { (void)with; return 0x1122334455667788; }
static chip *c;

static uint32_t rd(int cpu, uint32_t at) { return (uint32_t)chip_device(c, cpu, 0, at, 4, false, 0); }
static void wr(int cpu, uint32_t at, uint32_t v) { chip_device(c, cpu, 0, at, 4, true, v); }
static uint64_t get(int cpu, uint32_t r) { return chip_register(c, cpu, 0, r, false, 0); }
static void set(int cpu, uint32_t r, uint64_t v) { chip_register(c, cpu, 0, r, true, v); }

static void interrupts(void) {
    const uint32_t a = CHIP_AIC;
    assert((rd(0, a + 4) & 0xffff) == CHIP_LINES && rd(1, a + 0x2000) == 1);
    chip_line(c, 0x1b3, true);
    assert(!chip_irq(c, 0));
    wr(0, a + 0x3000 + 4 * 0x1b3, 1);
    wr(0, a + 0x4180 + 4 * (0x1b3 / 32), 1u << 0x1b3 % 32);
    assert(chip_irq(c, 0) && !chip_irq(c, 1));
    assert(!rd(1, a + 0x2004));
    assert(rd(0, a + 0x2004) == (1u << 16 | 0x1b3) && !chip_irq(c, 0) && !rd(0, a + 0x2004));
    assert(rd(0, a + 0x4200 + 4 * (0x1b3 / 32)) >> 0x1b3 % 32 & 1);
    wr(0, a + 0x4180 + 4 * (0x1b3 / 32), 1u << 0x1b3 % 32);
    assert(chip_irq(c, 0));
    chip_line(c, 0x1b3, false);
    assert(!chip_irq(c, 0));
    wr(0, a + 0x3000 + 4 * 5, 2), wr(0, a + 0x4180, 1u << 5), wr(0, a + 0x4000, 1u << 5);
    assert(!chip_irq(c, 0) && chip_irq(c, 1) && rd(1, a + 0x2004) == (1u << 16 | 5));
    wr(1, a + 0x4080, 1u << 5), wr(1, a + 0x4180, 1u << 5);
    assert(!chip_irq(c, 1));

    wr(0, a + 0x2008, 1u << 1);
    assert(!chip_irq(c, 1));
    wr(1, a + 0x2028, 1u | 1u << 31);
    assert(chip_irq(c, 1) && rd(1, a + 0x2004) == (4u << 16 | 1) && !chip_irq(c, 1));
    wr(1, a + 0x200c, 1), wr(1, a + 0x2028, 1);
    assert(!chip_irq(c, 1));
    wr(1, a + 0x2008, 1u << 31);
    assert(chip_irq(c, 1) && !chip_irq(c, 0) && rd(0, a + 0x5084) == (4u << 16 | 2));
    assert(rd(0, CHIP_CLOCK + 0x20) == 0x55667788 && rd(0, CHIP_CLOCK + 0x28) == 0x11223344);
}

static void serial(void) {
    const uint32_t u = CHIP_UART;
    wr(0, u, 3), wr(0, u + 4, 0x405), wr(0, u + 8, 3);
    assert(rd(0, u + 4) == 0x405 && (rd(0, u + 0x10) & 7) == 6);
    for (const char *s = "Darwin"; *s; s++) wr(0, u + 0x20, (uint8_t)*s);
    chip_device(c, 0, 0, u + 0x20, 1, true, '!');
    assert(!strcmp(said, "Darwin!"));
    chip_type(c, 'x'), chip_type(c, 'y');
    assert(rd(0, u + 0x10) & 1 && rd(0, u + 0x18) == 2 && rd(0, u + 0x24) == 'x' && rd(0, u + 0x24) == 'y' && !(rd(0, u + 0x10) & 1));
    for (int i = 0; i < 1000; i++) chip_type(c, (uint8_t)i);
    for (int i = 0; i < 255; i++) assert(rd(0, u + 0x24) == (uint8_t)i);
    assert(!(rd(0, u + 0x10) & 1));
}

static void memory_lock(void) {
    assert(rd(0, CHIP_LOCK + LOCK_FIRST) == 0x401 && rd(0, CHIP_LOCK + LOCK_LAST) == 0x7ff && !rd(0, CHIP_LOCK + LOCK_LOCK));
    wr(0, CHIP_LOCK + LOCK_LOCK, 1), wr(0, CHIP_LOCK + LOCK_FIRST, 0);
    assert(rd(0, CHIP_LOCK + LOCK_LOCK) == 1 && rd(0, CHIP_LOCK + LOCK_FIRST) == 0x401);
}

static void registers(void) {
    const uint32_t apctl = CHIP_REG(3, 4, 15, 0, 4), local = CHIP_REG(3, 5, 15, 0, 0), global = CHIP_REG(3, 5, 15, 0, 1), state = CHIP_REG(3, 5, 15, 1, 1);
    assert(get(0, apctl) & 2);
    set(0, apctl, 5);
    assert(get(0, apctl) == 7 && get(1, apctl) == 2);
    for (uint32_t i = 0; i < 128; i++) set(0, CHIP_REG(3, i / 64, 15, i / 8 % 8, i % 8), 1000 + i);
    for (uint32_t i = 0; i < 128; i++) assert(get(0, CHIP_REG(3, i / 64, 15, i / 8 % 8, i % 8)) == 1000 + i);
    assert(!chip_fiq(c, 0) && !chip_fiq(c, 1));
    set(0, local, 1);
    assert(!chip_fiq(c, 0) && !chip_fiq(c, 1));
    set(0, local, 0);
    assert(chip_fiq(c, 0) && get(0, state) == 1);
    set(0, state, 1);
    assert(!chip_fiq(c, 0) && !get(0, state));
    set(0, global, 2u << 28 | 1u << 16);
    assert(chip_fiq(c, 1));
    set(0, global, 1u << 28 | 1u << 16);
    assert(!chip_fiq(c, 1));
}

static void unknown(void) {
    chip_device(c, 0, 0x1234, 0x10e40008, 8, true, 0x1111111122222222);
    assert(chip_device(c, 0, 0, 0x10e40008, 8, false, 0) == 0x1111111122222222 && rd(0, 0x10e4000c) == 0x11111111 && !rd(0, 0x10e40010));
    for (uint32_t i = 0; i < 3000; i++) wr(0, 0x20000000 + 4 * i, i);
    assert(rd(0, 0x20000000 + 4 * 500) == 500 && !rd(0, 0x20000000 + 4 * 2999));
}

static void processors(void) {
    assert(c->power == 1);
    wr(0, CHIP_AIC + 0x4000 + 4 * 17, 2), assert(c->power == 3 && !(rd(0, CHIP_AIC + 0x4000 + 4 * 17) & 2));
    wr(0, CHIP_AIC + 0x4000 + 4 * 17, 1u << 9), assert(c->power == 3);
}

int main(void) {
    c = calloc(1, sizeof *c);
    c->now = now, c->print = print;
    chip_start(c, 2, 0x801004000, 0x802000000, 0x800000000);
    c->mpidr[1] = 0x100;
    interrupts(), serial(), memory_lock(), registers(), unknown(), processors();
    free(c);
    puts("old chip's tests passed");
    return 0;
}

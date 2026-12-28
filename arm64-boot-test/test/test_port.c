#include "../old/port.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static uint64_t asked;
static bool behind(uint64_t pa, unsigned size, bool write, uint64_t *v) {
    asked = pa;
    (void)size;
    if (!write) *v = pa >= PORT_MEMORY ? 7 : (pa & 0xfff) == 0xe ? 0 : 0x10001af4;
    return true;
}
static uint64_t in(port *p, uint64_t at, unsigned size) { uint64_t v = 0; assert(port_access(p, at, size, false, &v)); return v; }
static void out(port *p, uint64_t at, unsigned size, uint64_t v) { assert(port_access(p, at, size, true, &v)); }

int main(void) {
    port *p = calloc(1, sizeof *p);
    p->behind = behind;
    port_start(p);
    uint64_t v = 0, regs = PORT_REGS + 6 * PORT_BLOCK, glue = PORT_REGS + 7 * PORT_BLOCK;
    assert(!port_access(p, 0x3b100000, 4, false, &v));
    assert(in(p, PORT_SPACE, 4) == 0x100c106b && in(p, PORT_SPACE + 0xe, 1) == 1 && in(p, PORT_SPACE + 0x72, 2) == 0x42);
    assert(in(p, PORT_SPACE + 0x100000, 4) == 0xffffffff);
    out(p, regs + 0x800, 4, 1), assert(in(p, regs + 0x804, 4) == 1);
    out(p, glue, 4, 1), assert(in(p, glue, 4) == 5);
    out(p, glue, 4, 3), assert(in(p, glue, 4) == 0xf);
    out(p, regs + 0x104, 4, 0xff512fff);
    assert(!in(p, regs + 0x208, 4) && !port_line(p)), out(p, regs + 0x80, 4, 1), assert(in(p, regs + 0x208, 4) == 1 && port_line(p) && in(p, regs + 0x100, 4) == 0x1000);
    out(p, PORT_SPACE + 0x18, 4, 0x00010100);
    assert(in(p, PORT_SPACE + 0x18, 4) == 0x00010100 && in(p, PORT_SPACE + 0x82, 2) == 0x2011);
    assert(in(p, PORT_SPACE + 0x100000, 4) == 0x10001af4 && asked == PORT_INNER_SPACE + 0x8000);
    in(p, PORT_SPACE + 0x103004, 4), assert(asked == PORT_INNER_SPACE + 0x20004);
    assert(in(p, PORT_SPACE + 0x10000e, 1) & 0x80 && !(in(p, PORT_SPACE + 0x10100e, 1) & 0x80));
    assert(in(p, PORT_SPACE + 0x108000, 4) == 0xffffffff);
    assert(in(p, PORT_MEMORY + 0x20, 4) == 7 && asked == PORT_MEMORY + 0x20);
    out(p, PORT_SPACE, 4, 0), assert((in(p, PORT_SPACE, 2)) == 0x106b);
    out(p, regs + 0x100, 4, ~0u), assert(!in(p, regs + 0x100, 4) && !port_line(p));
    free(p);
    puts("old port's tests passed");
    return 0;
}

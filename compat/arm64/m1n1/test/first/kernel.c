/* Stands in for macOS's kernel where m1n1 runs under emulation on Linux: says in which state it was started. */
typedef unsigned long u64;
#define REG(r) ({ u64 v; __asm__ volatile("mrs %0, " #r : "=r"(v)); v; })

static void say(volatile unsigned *port, const char *s) { while (*s) *port = (unsigned char)*s++; }
static void number(volatile unsigned *port, const char *name, u64 v) {
    say(port, name);
    for (int i = 60; i >= 0; i -= 4) if (v >> i || !i) { for (; i >= 0; i -= 4) *port = (unsigned)"0123456789abcdef"[v >> i & 15]; break; }
}

__attribute__((aligned(16), used)) static char stack[4096];

__attribute__((naked, section(".start"))) void start(void) { __asm__("adr x9, stack + 4096\n mov sp, x9\n b kernel"); }

void kernel(u64 args) {
    volatile unsigned *port = (unsigned *)0x20010000;
    say(port, "stand-in kernel: started");
    number(port, ", arguments at 0x", args);
    number(port, " revision and version 0x", *(unsigned *)args);
    number(port, ", CurrentEL 0x", REG(CurrentEL));
    number(port, " SCTLR 0x", REG(SCTLR_EL1));
    number(port, " DAIF 0x", REG(DAIF));
    number(port, " MPIDR 0x", REG(MPIDR_EL1));
    say(port, "\n");
    __asm__("hvc #0x55");
}

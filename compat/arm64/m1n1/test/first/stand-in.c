/* Stands in for m1n1 where it can't be fetched: greets, asks for work as m1n1 does, and starts what it's told to. */
typedef unsigned long u64;
typedef unsigned int u32;
__attribute__((aligned(16), used)) static char stack[4096];
__attribute__((naked, section(".start"))) void start(void) { __asm__("adr x9, stack + 4096\n mov sp, x9\n b loader"); }
static volatile u32 *const port = (u32 *)0x20010000;
static void put(unsigned char c) { while (!(port[4] & 2)); port[8] = c; }
static unsigned char get(void) { while (!(port[4] & 1)); return (unsigned char)port[9]; }
static u32 sum(const unsigned char *p, int n) { u32 s = 0xDEADBEEF; while (n--) s = s * 31337 + (*p++ ^ 0x5A); return s ^ 0xADDEDBAD; }
static void reply(u32 kind) {
    u32 f[9] = {kind};
    f[8] = sum((unsigned char *)f, 32);
    for (int i = 0; i < 36; i++) put(((unsigned char *)f)[i]);
}
void loader(u64 args) {
    u64 f[8];
    for (const char *s = "stand-in for m1n1\n"; *s; s++) put((unsigned char)*s);
    __asm__("mrs x0, s3_0_c15_c1_0" ::: "x0");
    if (*(volatile u32 *)0x23500000) put('?');
    reply(0x04AA55FF);
    for (int i = 0; i < 64; i++) ((unsigned char *)f)[i] = get();
    reply(0x01AA55FF);
    u32 *w = (u32 *)f;
    if (w[1] == 11) ((void (*)(u64))(w[3] | (u64)w[4] << 32))(w[5] | (u64)w[6] << 32);
}

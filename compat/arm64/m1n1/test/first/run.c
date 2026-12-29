/* run M1N1.bin KERNEL.bin [MIDR [TREE]]: m1n1 unchanged, put in place by src/first.c and answered by its port, under emulation (Unicorn), up to a stand-in for the kernel. */
#define main loader_main
#include "../test_loader.c"
#undef main
#include "../../src/first.h"
#include <inttypes.h>
#include <unicorn/unicorn.h>

static uint64_t midr, ended;
static struct { uint32_t word; unsigned n; uint64_t pc; } odd[64];
static struct { uint64_t page; unsigned n; uint64_t pc; } outside[64];

static void text(char c) { if (c != '\r') putchar(c); }

static uint64_t port_read(uc_engine *u, uint64_t off, unsigned size, void *x) {
    uint64_t v = 0;
    if (!first_port(off & 0xffff, false, &v)) v = off == 0x18 ? 0x90 : 0;
    return v;
}

static void port_write(uc_engine *u, uint64_t off, unsigned size, uint64_t v, void *x) {
    if (!first_port(off & 0xffff, true, &v) && !off) text((char)v);
}

static uint64_t pc_of(uc_engine *u) { uint64_t p; uc_reg_read(u, UC_ARM64_REG_PC, &p); return p; }

static bool nothing_there(uc_engine *u, uc_mem_type t, uint64_t at, int size, int64_t v, void *x) {
    uint64_t pa = at & ~0xfffull;
    for (int i = 0; i < 64; i++) {
        if (outside[i].n && outside[i].page != pa) continue;
        if (!outside[i].n++) outside[i].page = pa, outside[i].pc = pc_of(u);
        break;
    }
    return !uc_mem_map(u, pa, 0x1000, UC_PROT_READ | UC_PROT_WRITE);
}

static void walk(uc_engine *u, uint64_t at) {
    uint64_t t0, tcr;
    uc_reg_read(u, UC_ARM64_REG_TTBR0_EL1, &t0);
    uc_arm64_cp_reg r = {.crn = 2, .crm = 0, .op0 = 3, .op1 = 0, .op2 = 2};
    uc_reg_read(u, UC_ARM64_REG_CP_REG, &r);
    tcr = r.val;
    unsigned bits = 64 - (tcr & 63), page = (tcr >> 14 & 3) == 2 ? 14 : (tcr >> 14 & 3) == 1 ? 16 : 12, per = page - 3, level = 4 - (bits - page + per - 1) / per;
    printf("translation of %#" PRIx64 ": TCR %#" PRIx64 ", TTBR0 %#" PRIx64 "\n", at, tcr, t0);
    uint64_t table = t0 & 0xfffffffff000;
    for (; level < 4; level++) {
        unsigned shift = page + per * (3 - level);
        uint64_t d = 0, i = at >> shift & ((1u << per) - 1);
        if (uc_mem_read(u, table + i * 8, &d, 8)) printf("  level %u: can't be read\n", level);
        printf("  level %u: entry %#" PRIx64 "\n", level, d);
        if ((d & 3) != 3) break;
        table = d & 0xffffffffffff & ~((1ull << page) - 1);
    }
}

static void exception(uc_engine *u, uint32_t kind, void *x) {
    uint64_t pc = pc_of(u);
    uint32_t w = 0;
    uc_mem_read(u, pc, &w, 4);
    if (kind == 2 || kind == 11) uc_mem_read(u, pc - 4, &w, 4);
    if (w == (0xd4000002 | 0x55 << 5)) { ended = 1; uc_emu_stop(u); return; }
    for (int i = 0; i < 64; i++) {
        if (odd[i].n && odd[i].word != w) continue;
        if (!odd[i].n++) odd[i].word = w, odd[i].pc = pc;
        break;
    }
    if (kind == 3) walk(u, pc);
    if (kind != 1) { printf("\nexception %u at %#" PRIx64 "\n", kind, pc); uc_emu_stop(u); return; }
    if ((w & 0xfff00000) == 0xd5300000 && (w & 31) != 31) { uint64_t zero = 0; uc_reg_write(u, UC_ARM64_REG_X0 + (int)(w & 31), &zero); }
    pc += 4;
    uc_reg_write(u, UC_ARM64_REG_PC, &pc);
}

static uint32_t read_register(uc_engine *u, uc_arm64_reg reg, const uc_arm64_cp_reg *r, void *x) {
    if (!midr || r->op0 != 3 || r->op1 || r->crn || r->crm || r->op2) return 0;
    uc_reg_write(u, (int)reg, &midr);
    return 1;
}

static blob load(const char *path) {
    FILE *f = fopen(path, "rb");
    blob b = {0};
    if (!f) return b;
    fseek(f, 0, SEEK_END), b.len = (size_t)ftell(f), rewind(f);
    b.data = malloc(b.len);
    if (fread(b.data, 1, b.len, f) != b.len) b.len = 0;
    fclose(f);
    return b;
}

#define OK(x) do { uc_err e = (x); if (e) return printf("%s: %s\n", #x, uc_strerror(e)), 1; } while (0)

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    setvbuf(stdout, NULL, _IOLBF, 0);
    midr = argc > 3 ? strtoull(argv[3], NULL, 0) : 0;
    blob image = load(argv[1]), kernel = load(argv[2]);
    uint8_t tc[100] = {0}, rd_image[5000] = {0};
    boot_inputs in = {.kernel = make_kernel(), .devicetree = make_tree(), .trustcache = {tc, sizeof tc}, .ramdisk = {rd_image, sizeof rd_image}, .bootargs = "-v", .slide_blocks = 5};
    if (argc > 4) in.devicetree = load(argv[4]);
    dt_node *t = dt_parse(in.devicetree.data, in.devicetree.len);
    if (!t) return puts("the device tree can't be read"), 1;
    if (argc > 4) goto real;
    dt_ensure(t, "arm-io/uart0");
real:
    free(in.devicetree.data);
    in.devicetree = (blob){calloc(1, dt_size(t)), dt_size(t)};
    dt_write(t, in.devicetree.data);
    machine m = {.ram_base = 0x100000000, .ram_size = 1024ull << 20, .gicd = 0x10000000, .gicd_size = 0x10000, .gicr = 0x10010000, .gicr_size = 0x20000, .uart = 0x20010000, .rtc = 0x20050000, .cpus = 1, .timebase = 24000000};
    uint8_t *ram = aligned_alloc(0x4000, m.ram_size), *before;
    memset(ram, 0, m.ram_size);
    boot_layout l;
    first_layout f;
    if (boot_place(&m, &in, ram, &l)) return printf("%s\n", l.error), 1;
    memcpy(ram + (l.entry_pa - m.ram_base), kernel.data, kernel.len);
    if (first_place(&m, &l, ram, image, &f)) return puts("m1n1 doesn't fit"), 1;
    size_t kept = l.top_pa - l.load_start;
    memcpy(before = malloc(kept), ram + (l.load_start - m.ram_base), kept);
    first_start(text, NULL, l.entry_pa, l.bootargs_pa);

    uc_engine *u;
    uc_hook h[4];
    OK(uc_open(UC_ARCH_ARM64, UC_MODE_ARM, &u));
    OK(uc_ctl_set_cpu_model(u, UC_CPU_ARM64_MAX));
    OK(uc_mem_map_ptr(u, m.ram_base, m.ram_size, UC_PROT_ALL, ram));
    OK(uc_mmio_map(u, m.uart, 0x10000, port_read, NULL, port_write, NULL));
    OK(uc_hook_add(u, &h[0], UC_HOOK_MEM_READ_UNMAPPED | UC_HOOK_MEM_WRITE_UNMAPPED, nothing_there, NULL, 1, 0));
    OK(uc_hook_add(u, &h[1], UC_HOOK_INTR, exception, NULL, 1, 0));
    OK(uc_hook_add(u, &h[2], UC_HOOK_INSN, read_register, NULL, 1, 0, UC_ARM64_INS_MRS));
    uint64_t v = f.bootargs_pa, state = 0x3c5, control = 0x30d00800, fp = 3 << 20;
    OK(uc_reg_write(u, UC_ARM64_REG_PSTATE, &state));
    OK(uc_reg_write(u, UC_ARM64_REG_X0, &v));
    OK(uc_reg_write(u, UC_ARM64_REG_CPACR_EL1, &fp));
    uc_arm64_cp_reg sctlr = {.crn = 1, .crm = 0, .op0 = 3, .op1 = 0, .op2 = 0, .val = control};
    OK(uc_reg_write(u, UC_ARM64_REG_CP_REG, &sctlr));
    uc_arm64_cp_reg scr = {.crn = 1, .crm = 1, .op0 = 3, .op1 = 6, .op2 = 0, .val = 0x400}; /* else Unicorn 2.1.4 finds nothing behind any page table */
    OK(uc_reg_write(u, UC_ARM64_REG_CP_REG, &scr));
    uc_err e = uc_emu_start(u, f.entry_pa, 0, 50ull * 1000000, 0);
    /* The stand-in kernel has its own memory in there, which it may write to. */
    memcpy(ram + (l.entry_pa - m.ram_base), kernel.data, kernel.len);
    printf("\nended %s at %#" PRIx64 " (m1n1 starts at %#" PRIx64 "), port state %d, what the loader placed is %s\n", ended ? "by the stand-in kernel" : e ? uc_strerror(e) : "by time", pc_of(u), f.entry_pa - 0x800, first_state(),
           memcmp(before, ram + (l.load_start - m.ram_base), kept) ? "CHANGED" : "unchanged");
    size_t lo = 0, hi = kept, n = 0;
    const uint8_t *after = ram + (l.load_start - m.ram_base);
    while (lo < kept && before[lo] == after[lo]) lo++;
    while (hi > lo && before[hi - 1] == after[hi - 1]) hi--;
    for (size_t i = lo; i < hi; i++) n += before[i] != after[i];
    if (n) printf("%zu bytes changed, from %#" PRIx64 " to %#" PRIx64 " (kernel %#" PRIx64 ", its arguments %#" PRIx64 ")\n", n, l.load_start + lo, l.load_start + hi, l.kc_pa, l.bootargs_pa);
    for (int i = 0; i < 64 && odd[i].n; i++) printf("not understood: %08x %u times, first at m1n1+%#" PRIx64 "\n", odd[i].word, odd[i].n, odd[i].pc - f.entry_pa + 0x800);
    for (int i = 0; i < 64 && outside[i].n; i++) printf("no device: %#" PRIx64 " %u times, first at m1n1+%#" PRIx64 "\n", outside[i].page, outside[i].n, outside[i].pc - f.entry_pa + 0x800);
    return !ended;
}

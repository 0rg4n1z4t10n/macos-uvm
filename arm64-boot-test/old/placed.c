/* placed KERNEL [PROCESSORS]: lays a kernel for the A12Z out in memory as uvm-old-start would, and says where things lie. Runs nothing of it. */
#include "chip.h"
#include "place.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>

static double ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }

int main(int argc, char **argv) {
    struct stat st;
    int fd = argc > 1 ? open(argv[1], O_RDONLY) : -1;
    if (fd < 0 || fstat(fd, &st)) return 2;
    machine m = {.ram_base = 0x800000000, .ram_size = 3ull << 30, .cpus = argc > 2 ? atoi(argv[2]) : 1, .timebase = 24000000};
    boot_inputs in = {.kernel = {mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0), (size_t)st.st_size}, .bootargs = "-v serial=3", .machine_id = 0x7576};
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    boot_layout *l = calloc(1, sizeof *l);
    uint64_t readonly[2];
    old_port = true, old_spares[0] = CHIP_REG(3, 0, 13, 0, 7), old_spares[1] = CHIP_REG(3, 3, 13, 0, 5), old_spares[2] = CHIP_REG(2, 0, 0, 5, 4), old_spares[3] = CHIP_REG(2, 0, 0, 4, 4), old_answer = CHIP_REG(3, 3, 13, 0, 7);
    double before = ms();
    if (old_place(&m, &in, ram, l, readonly)) return printf("error: %s\n", l->error), 1;
    double took = ms() - before;
    printf("Darwin %d, %d parts, %.1f MB at %#llx = %#llx, entry %#llx, tree %#llx + %llu, arguments %#llx, top %#llx, locked %#llx to %#llx, expects SSBS in %d places (%d changed), old settings store %d, sites %d, UUID %s\n", l->darwin,
           l->nkexts, l->kc_size / 1e6, (unsigned long long)l->kc_pa, (unsigned long long)l->kc_va, (unsigned long long)l->entry_pa, (unsigned long long)l->dt_pa, (unsigned long long)l->dt_size,
           (unsigned long long)l->bootargs_pa, (unsigned long long)l->top_pa, (unsigned long long)readonly[0], (unsigned long long)readonly[1], l->nssbs, without_ssbs(ram, l), l->old_nvram, l->nsites, l->kernel_uuid);
    /* A second time with the kernel's image prepared, as the monitor does it: all but the kernel has to come out the same. */
    uint32_t none = 0;
    boot_inputs again = in;
    again.sites = &none, again.darwin = l->darwin, again.halt_at = l->halt_va ? (uint32_t)(l->halt_va - l->kc_va) : 0;
    uint8_t *other = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    boot_layout *l2 = calloc(1, sizeof *l2);
    uint64_t readonly2[2], kernel = l->kc_pa - m.ram_base, end = kernel + l->kc_size, top = l->top_pa - m.ram_base;
    double t0 = ms();
    int bad = old_place(&m, &again, other, l2, readonly2);
    double t1 = ms();
    printf("placed in %.1f ms, with a prepared kernel in %.1f ms: %s\n", took, t1 - t0, bad ? l2->error : memcmp(ram, other, kernel) || memcmp(ram + end, other + end, top - end) || memcmp(readonly, readonly2, sizeof readonly) || l->entry_pa != l2->entry_pa || l->dt_pa != l2->dt_pa ? "DIFFERENT" : "the same");
    printf("console's number written at %#llx and %#llx\n", (unsigned long long)l->console_va[0], (unsigned long long)l->console_va[1]);
    dt_node *full = dt_parse(ram + (l->dt_pa - m.ram_base), l->dt_size);
    if (!full) return puts("error: the tree in memory can't be read"), 1;
    dt_dump_shape(dt_path(full, "arm-io/apcie"), 0);
    if (m.cpus > 1) dt_dump_shape(dt_path(full, "arm-io/gpio"), 0), dt_dump_shape(dt_path(full, "cpus"), 0);
    printf("as a kernel for VMs, the memory switch: answered %d\n", vm_answer_switch(ram + (l->kc_pa - m.ram_base), l->kc_size, CHIP_REG(3, 3, 13, 0, 7)));
    printf("the kernel's own exception vectors are at %#llx of its code\n", (unsigned long long)old_vectors);
    printf("waits for a clock chip cut: %d, the host's time: %d, a built-in disk: %d, waits for a settings store cut: %d, for a cipher: %d, packs memory itself: %d, uses of a register moved: %d, the memory switch: answered %d, hidden %d, idle pictures left out: %d, shorter swaps taken: %d\n", old_clock_waits, old_time, old_built_in, old_no_store, old_no_cipher, old_packs_itself, old_moved_register, old_switch_answered, old_no_switch, old_idle_left_out, old_swaps_taken);
    /* Every register that the kernel and its drivers name in code, with the number of places. */
    static unsigned uses[0x8000];
    const uint8_t *k = ram + (l->kc_pa - m.ram_base);
    uint64_t off = 32, v;
    uint32_t n, size, kind, w;
    memcpy(&n, k + 16, 4);
    for (; n--; off += size) {
        memcpy(&kind, k + off, 4), memcpy(&size, k + off + 4, 4), memcpy(&w, k + off + 60, 4);
        if (kind != 0x19 || !(w & 4)) continue;
        uint64_t fo, fs;
        memcpy(&fo, k + off + 40, 8), memcpy(&fs, k + off + 48, 8);
        for (v = 0; v + 4 <= fs; v += 4) if (memcpy(&w, k + fo + v, 4), w >> 22 == 0x354 && w >> 20 & 1) uses[w >> 5 & 0x7fff]++;
    }
    for (unsigned r = 0; r < 0x8000; r++) if (uses[r]) printf("S%u_%u_c%u_c%u_%u*%u ", 2 + (r >> 14), r >> 11 & 7, r >> 7 & 15, r >> 3 & 15, r & 7, uses[r]);
    printf("\n");
    return 0;
}

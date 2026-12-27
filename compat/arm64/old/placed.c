/* placed KERNEL [PROCESSORS]: lays a kernel for the A12Z out in memory as uvm-old-start would, and says where things lie. Runs nothing of it. */
#include "chip.h"
#include "place.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>

int main(int argc, char **argv) {
    struct stat st;
    int fd = argc > 1 ? open(argv[1], O_RDONLY) : -1;
    if (fd < 0 || fstat(fd, &st)) return 2;
    machine m = {.ram_base = 0x800000000, .ram_size = 3ull << 30, .cpus = argc > 2 ? atoi(argv[2]) : 1, .timebase = 24000000};
    boot_inputs in = {.kernel = {mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0), (size_t)st.st_size}, .bootargs = "-v serial=3", .machine_id = 0x7576};
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    boot_layout *l = calloc(1, sizeof *l);
    uint64_t readonly[2];
    old_port = true;
    if (old_place(&m, &in, ram, l, readonly)) return printf("error: %s\n", l->error), 1;
    printf("Darwin %d, %d parts, %.1f MB at %#llx = %#llx, entry %#llx, tree %#llx + %llu, arguments %#llx, top %#llx, locked %#llx to %#llx, expects SSBS in %d places (%d changed), old settings store %d, sites %d, UUID %s\n", l->darwin,
           l->nkexts, l->kc_size / 1e6, (unsigned long long)l->kc_pa, (unsigned long long)l->kc_va, (unsigned long long)l->entry_pa, (unsigned long long)l->dt_pa, (unsigned long long)l->dt_size,
           (unsigned long long)l->bootargs_pa, (unsigned long long)l->top_pa, (unsigned long long)readonly[0], (unsigned long long)readonly[1], l->nssbs, without_ssbs(ram, l), l->old_nvram, l->nsites, l->kernel_uuid);
    dt_node *full = dt_parse(ram + (l->dt_pa - m.ram_base), l->dt_size);
    if (!full) return puts("error: the tree in memory can't be read"), 1;
    dt_dump_shape(dt_path(full, "arm-io/apcie"), 0);
    if (m.cpus > 1) dt_dump_shape(dt_path(full, "arm-io/gpio"), 0), dt_dump_shape(dt_path(full, "cpus"), 0);
    printf("waits for a clock chip cut: %d\n", old_clock_waits);
    return 0;
}

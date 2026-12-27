/* place11 KERNEL TRUSTCACHE RAMDISK [CPUS]: lays a kernel out in memory with the boot test's own loader and a device tree of our own, as a start on a Mac would, and tells which of the loader's places are in it. Runs nothing. */
#include "loader.h"
#include "own_tree.h"
#include "shorten.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static blob map(const char *path) {
    struct stat st;
    int fd = open(path, O_RDONLY);
    if (fd < 0 || fstat(fd, &st)) return (blob){NULL, 0};
    void *p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    return p == MAP_FAILED ? (blob){NULL, 0} : (blob){p, (size_t)st.st_size};
}

static void place(const char *name, const boot_layout *l, uint64_t va) { printf("  %-34s %#llx %s\n", name, (unsigned long long)(va ? va - l->kc_va : 0), va ? boot_symbol(l, va) ?: "?" : "NOT FOUND"); }

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    int cpus = argc > 4 ? atoi(argv[4]) : 4;
    machine m = {.ram_base = 0x100000000, .ram_size = 4ull << 30, .gicd = 0x10000000, .gicd_size = 0x10000, .gicr = 0x10010000, .gicr_size = 0x20000ull * (unsigned)cpus, .uart = 0x20010000, .rtc = 0x20050000,
                 .cpus = cpus, .timebase = 24000000, .minimal_tree = 1, .ecam = 0x40000000, .ecam_size = 0x10000000, .pci_mem = 0x50000000, .pci_mem_size = 0x2fff0000, .msi_frame = 0x1fff0000};
    dt_node *own = own_tree(16);
    blob tree = {malloc(dt_size(own)), dt_size(own)};
    dt_write(own, tree.data);
    boot_inputs in = {.kernel = map(argv[1]), .devicetree = tree, .trustcache = map(argv[2]), .ramdisk = map(argv[3]), .bootargs = "-restore -noprogress -nobsdmgroot serial=3 -v wdt=-1 keepsyms=1 uvm.net=0", .sip_flags = 0xfff};
    boot_layout *l = calloc(1, sizeof *l);
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    if (!in.kernel.data || !in.trustcache.data || !in.ramdisk.data || ram == MAP_FAILED) return 2;
    if (boot_place(&m, &in, ram, l)) return printf("error: %s\n", l->error), 1;
    printf("placed: kernel %.1f MB, %d parts, Darwin %d, entry %#llx, kernel at %#llx, disk %.1f MB at %#llx, trust cache %zu bytes, tree %llu bytes\n", l->kc_size / 1e6, l->nkexts, l->darwin, (unsigned long long)l->entry_pa,
           (unsigned long long)l->kc_va, in.ramdisk.len / 1e6, (unsigned long long)l->ramdisk_pa, in.trustcache.len, (unsigned long long)l->dt_size);
    int kinds[8] = {0}, unknown = 0;
    for (int i = 0; i < l->nsites; i++) {
        int k = key_call_at(ram + (l->site_va[i] - l->virt_base));
        if (k < 0) unknown++; else kinds[k]++;
        printf("  call %d %#llx %s\n", k, (unsigned long long)(l->site_va[i] - l->kc_va), boot_symbol(l, l->site_va[i]) ?: "?");
    }
    printf("calls for keys: %d; by number", l->nsites);
    for (int i = 0; i < 7; i++) printf(" %d:%d", i, kinds[i]);
    printf(" none: %d; left out with one key set: %d\n", unknown, key_calls_change(ram, l, true, false));
    place("wait after a nonce slot", l, l->sleep_va), place("check of the start disk", l, l->root_check_va), place("halt", l, l->halt_va), place("kind of system", l, l->variant_va);
    place("check of signed pages", l, l->page_check_va), place("kind of release", l, l->release_type_va);
    printf("  a processor without SSBS: %d places; release says Restore: %s; key store's storage: %s; PCI by %s\n", without_ssbs(ram, l), is_restore_system(ram, l) ? "yes" : "no", storage_answers_late(ram, l, 50) ? "found" : "not found", l->pci_lines ? "lines" : "messages");
    char list[64], path[] = "/tmp/list-XXXXXX";
    list_size size = {0, 0};
    int file = mkstemp(path);
    bool made = list_name(in.kernel, list) && !list_make(in.kernel, ram + (l->kc_pa - m.ram_base), path, &size);
    printf("  shorter list of drivers: %s, %zu of %zu bytes\n", made ? "made" : "not made", size.bytes, size.was);
    close(file), unlink(path);
    dt_node *full = dt_parse(ram + (l->dt_pa - m.ram_base), l->dt_size);
    if (!full) return puts("error: the tree in memory can't be read"), 1;
    dt_dump_shape(full, 0);
    return 0;
}

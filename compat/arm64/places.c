/* places KERNEL DEVICETREE TRUSTCACHE: puts a macOS kernel for a virtual Mac in memory with the boot test's own loader (arm64-boot-test/src) and tells as JSON
 * which of the places that it changes were found. Runs nothing. */
#include "loader.h"
#include "shorten.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static blob map(const char *path) {
    blob b = {NULL, 0};
    int fd = open(path, O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st)) return b;
    void *p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (p != MAP_FAILED) b.data = p, b.len = (size_t)st.st_size;
    return b;
}

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

int main(int argc, char **argv) {
    machine m = {.ram_base = 0x40000000, .ram_size = 4ull << 30, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000, .gicr_size = 0x80000,
                 .uart = 0x09000000, .rtc = 0x09010000, .cpus = 4, .timebase = 1000000000, .minimal_tree = 1, .soc = 0x08000000,
                 .ecam = 0x10000000, .ecam_size = 0x10000000, .pci_mem = 0x20000000, .pci_mem_size = 0x10000000, .msi_frame = 0x08020000};
    if (argc < 4) return 2;
    static uint8_t small[1 << 20];
    boot_inputs in = {.kernel = map(argv[1]), .devicetree = map(argv[2]), .trustcache = map(argv[3]), .ramdisk = {small, sizeof small}, .bootargs = ""};
    if (!in.kernel.data || !in.devicetree.data || !in.trustcache.data) return 2;
    boot_layout *l = calloc(1, sizeof *l);
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    if (ram == MAP_FAILED) return 2;
    int bad = boot_place(&m, &in, ram, l);
    bool waits = !bad && storage_answers_late(ram, l, 2500);
    unsigned calls = 0, ids[16] = {0}, others = 0;
    const uint8_t *k = ram + (l->kc_pa - m.ram_base);
    for (uint64_t o = 0; l->kc_size && o + 4 <= l->kc_size; o += 4) {
        if (rd32(k + o) != 0xd4000002) continue;
        calls++;
        /* The number of the call: "mov w0, #low; movk w0, #0xc100, lsl #16" or the other way round, shortly before. */
        uint32_t low = ~0u, high = 0;
        for (uint64_t b = o; b > 4 && b + 80 > o && (low == ~0u || !high); b -= 4) {
            uint32_t w = rd32(k + b - 4), v = w >> 5 & 0xffff;
            if ((w & 0x1f) || (w & 0x1f800000) != 0x12800000) continue;
            if (w >> 21 & 1) high = v;
            else low = v;
            if (high && low == ~0u && (w >> 29 & 3) == 2) low = 0;
        }
        if (high == 0xc100 && low < 16) ids[low]++;
        else others++;
    }
    char list[64], path[] = "/tmp/list-XXXXXX";
    list_size size = {0, 0};
    int file = mkstemp(path);
    if (bad || !list_name(in.kernel, list) || list_make(in.kernel, k, path, &size)) size.bytes = 0;
    close(file);
    unlink(path);
#define AT(x) (unsigned long long)((x) ? (x)-l->kc_va : 0)
    printf("{\"placed\": %s, \"error\": \"%s\", \"keys\": %d, \"calls\": %u, \"wait\": %llu, \"wait_ms\": %u, \"root\": %llu, \"halt\": %llu, \"variant\": %llu, "
           "\"load\": %llu, \"save\": %llu, \"sleep\": %llu, \"storage\": %s, \"size\": %llu, \"kexts\": %d, \"darwin\": %d, \"other_calls\": %u, \"list\": %zu, \"list_was\": %zu, \"ids\": [",
           bad ? "false" : "true", l->error, l->nsites, calls, AT(l->sleep_va), l->sleep_ms, AT(l->root_check_va), AT(l->halt_va), AT(l->variant_va),
           AT(l->storage_va[0]), AT(l->storage_va[1]), AT(l->storage_va[2]), waits ? "true" : "false", (unsigned long long)l->kc_size, l->nkexts, l->darwin, others, size.bytes, size.was);
    for (int i = 0; i < 8; i++) printf("%s%u", i ? ", " : "", ids[i]);
    puts("]}");
    return 0;
}

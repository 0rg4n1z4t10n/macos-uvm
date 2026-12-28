/* key-calls KERNEL DEVICETREE TRUSTCACHE: places a kernel as for a start, changes its calls for pointer-authentication keys in each of the four ways and tells as JSON what was found.
 * Every call in the kernel is also looked at on its own, with a wider look back, so a call that the loader misses shows. Runs nothing of the kernel. */
#include "../src/loader.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

static blob map(const char *path) {
    blob b = {NULL, 0};
    struct stat st;
    int fd = open(path, O_RDONLY);
    if (fd < 0 || fstat(fd, &st)) exit(2);
    b.len = (size_t)st.st_size;
    b.data = mmap(NULL, b.len, PROT_READ, MAP_PRIVATE, fd, 0);
    return b;
}

/* The function's number from up to 24 instructions back, not past another call or a return. */
static uint32_t number(const uint8_t *k, uint64_t o) {
    uint32_t part[2] = {~0u, ~0u};
    for (uint64_t b = o - 4; b > 4 && b + 96 > o; b -= 4) {
        uint32_t w = rd32(k + b);
        if (w == 0xd4000002 || w == 0xd65f03c0 || w == 0xd65f0fff) break;
        if ((w & 0x1f800000) != 0x12800000 || w & 0x1f || (w >> 21 & 3) > 1) continue;
        if (part[w >> 21 & 3] == ~0u) part[w >> 21 & 3] = w >> 5 & 0xffff;
    }
    return part[1] == ~0u ? 0 : part[1] << 16 | (part[0] == ~0u ? 0 : part[0]);
}

int main(int argc, char **argv) {
    machine m = {.ram_base = 0x40000000, .ram_size = 4ull << 30, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000, .gicr_size = 0x80000, .uart = 0x09000000, .rtc = 0x09010000,
                 .cpus = 4, .timebase = 1000000000, .minimal_tree = 1, .soc = 0x08000000, .ecam = 0x10000000, .ecam_size = 0x10000000, .pci_mem = 0x20000000, .pci_mem_size = 0x10000000};
    static uint8_t small[1 << 20];
    if (argc < 4) return 2;
    boot_inputs in = {.kernel = map(argv[1]), .devicetree = map(argv[2]), .trustcache = map(argv[3]), .ramdisk = {small, sizeof small}, .bootargs = ""};
    boot_layout *l = calloc(1, sizeof *l);
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    if (boot_place(&m, &in, ram, l)) return printf("{\"error\": \"%s\"}\n", l->error), 0;
    uint8_t *k = ram + (l->kc_pa - m.ram_base), *was = malloc(l->kc_size);
    memcpy(was, k, l->kc_size);
    int there[8] = {0}, found[8] = {0}, left[4], odd = 0, unknown = 0;
    for (uint64_t o = 128; o + 8 <= l->kc_size; o += 4) {
        if (rd32(k + o) != 0xd4000002) continue;
        uint32_t f = number(k, o);
        if (f >> 16 == 0xc100 && (f & 0xffff) < 8) there[f & 7]++;
    }
    for (int i = 0; i < l->nsites; i++) {
        int f = key_call_at(k + (l->site_va[i] - l->kc_va));
        if (f < 0) unknown++;
        else found[f]++;
    }
    for (int how = 0; how < 4; how++) {
        memcpy(k, was, l->kc_size);
        left[how] = key_calls_change(ram, l, how & 1, how & 2);
        int changed = 0, wanted = 0;
        for (uint64_t o = 0; o + 4 <= l->kc_size; o += 4) changed += rd32(k + o) != rd32(was + o);
        for (int i = 0; i < l->nsites; i++) {
            uint64_t o = l->site_va[i] - l->kc_va;
            wanted += (rd32(k + o) != rd32(was + o)) + (rd32(k + o + 4) != rd32(was + o + 4));
        }
        odd += changed != wanted;
    }
    int callers = 0;
    uint64_t check = l->page_check_va ? l->page_check_va - l->kc_va : 0;
    for (uint64_t o = 0; check && o + 4 <= l->kc_size; o += 4) {
        uint32_t w = rd32(was + o);
        callers += w >> 26 == 0x25 && o + (uint64_t)((int64_t)((uint64_t)w << 38) >> 36) == check;
    }
#define EIGHT(a) a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]
    bool same = true;
    for (int i = 3; i < 6; i++) same &= there[i] == found[i];
    printf("{\"right\": %s, \"calls\": \"%d %d %d %d %d %d %d %d\", \"found\": \"%d %d %d %d %d %d %d %d\", \"others\": %d, \"page_check\": \"%s, called from %d places\", \"darwin\": %d, \"release_type\": \"%s\", \"ssbs\": %d, \"left_out\": \"own keys %d, shared %d, all calls %d %d\"}\n",
           same && !odd && !left[2] && !left[3] && (l->darwin >= 2500 || l->release_type_va) ? "true" : "false", EIGHT(there), EIGHT(found), unknown, check ? "found" : "not found", callers, l->darwin,
           l->release_type_va ? "found" : l->darwin < 2500 ? "not found" : "not needed", l->nssbs, left[0], left[1], left[2], left[3]);
    return 0;
}

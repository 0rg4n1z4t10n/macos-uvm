/* The shared, shorter list of drivers: VMs with different settings, one after the other and at the same time, get the same memory as without the file, and none can change it.
 * With a KERNEL and a TREE, unpacked parts of a restore image, the same with those: test_shorten KERNEL TREE [LIST SHORT, files for Apple's list and ours] */
#include "../src/loader.h"
#include "../src/shorten.h"
#include "../src/dt.h"
#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define KBASE 0xfffffe0007004000ull
#define COUNT(a) (sizeof(a) / sizeof *(a))
#define VMS 24

static char folder[] = "/tmp/uvm-list-XXXXXX", placed_file[64], list_path[128];
static uint32_t *places;
static int nplaces;
static uint64_t list_at, list_room;

static blob slurp(const char *path) {
    int fd = open(path, O_RDONLY);
    struct stat st;
    assert(fd >= 0 && !fstat(fd, &st));
    void *p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    assert(p != MAP_FAILED);
    close(fd);
    return (blob){p, (size_t)st.st_size};
}

static uint8_t *w32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); return p + 4; }
static uint8_t *w64(uint8_t *p, uint64_t v) { memcpy(p, &v, 8); return p + 8; }

static uint8_t *segment(uint8_t *p, const char *name, uint64_t va, uint64_t vs, uint64_t fo, uint64_t fs, const char *section, uint64_t len) {
    p = w32(w32(p, 0x19), section ? 152 : 72);
    strncpy((char *)p, name, 16);
    p = w64(w64(w64(w64(p + 16, va), vs), fo), fs);
    p = w32(w32(w32(w32(p, 5), 5), section != NULL), 0);
    if (!section) return p;
    strncpy((char *)p, section, 16);
    strncpy((char *)p + 16, name, 16);
    w32(w64(w64(p + 32, va), len), (uint32_t)fo);
    return p + 80;
}

#define DRIVER(id, more) "<dict><key>CFBundleIdentifier</key><string>" id "</string><key>CFBundleName</key><string>x</string>" more "</dict>"
#define WAITS(name, for) "<key>" name "</key><dict><key>IOClass</key><string>C</string><key>IOProviderClass</key><string>" for "</string></dict>"
#define FOR(waits) "<key>IOKitPersonalities</key><dict>" waits "</dict>"
static const char LIST[] = "<dict><key>_PrelinkInfoDictionary</key><array>" DRIVER("com.apple.kpi.libkern", "")
    DRIVER("com.apple.iokit.IOHIDFamily", FOR(WAITS("Any", "IOHIDInterface") WAITS("Usb", "IOUSBHostInterface"))) DRIVER("com.apple.driver.AppleTopCaseDriverV2", FOR(WAITS("Built in", "IOHIDInterface")))
    DRIVER("com.apple.driver.AppleVirtIO", FOR(WAITS("Pci", "IOPCIDevice"))) DRIVER("com.apple.driver.AppleBluetoothMultitouch", FOR(WAITS("Hid", "IOHIDInterface"))) "</array></dict>";

static blob make_kernel(void) {
    blob b = {calloc(1, 0x14000), 0x14000};
    uint8_t *p = b.data;
    p = w32(w32(w32(w32(p, 0xfeedfacf), 0x0100000c), 0xc0000002), 12);
    p = w32(w32(w32(w32(p, 4), 72 + 72 + 152 + 288), 0), 0);
    p = segment(p, "__TEXT", KBASE, 0x8000, 0, 0x8000, NULL, 0);
    p = segment(p, "__DATA", KBASE + 0x8000, 0x8000, 0x8000, 0x8000, NULL, 0);
    p = segment(p, "__PRELINK_INFO", KBASE + 0x10000, 0x4000, 0x10000, 0x4000, "__info", sizeof LIST);
    p = w32(w32(w32(w32(p, 5), 288), 6), 68);
    w64(p + 32 * 8, KBASE + 0x4100);
    w32(w32(b.data + 0x4200, 0xd4000002), 0xb5000000);
    memcpy(b.data + 0x10000, LIST, sizeof LIST);
    return b;
}

static blob make_tree(void) {
    dt_node *r = calloc(1, sizeof *r);
    dt_setstr(r, "name", "device-tree");
    dt_ensure(r, "chosen/memory-map");
    char name[16];
    for (int i = 0; i < 8; i++) snprintf(name, sizeof name, "cpus/cpu%d", i), dt_setstr(dt_ensure(r, name), "state", "waiting");
    uint64_t ranges[3] = {0, 0, 0x100000000};
    dt_set(dt_ensure(r, "arm-io"), "ranges", ranges, 24);
    dt_ensure(r, "arm-io/gic");
    dt_ensure(r, "arm-io/pl031-rtc");
    dt_ensure(r, "options");
    blob b = {calloc(1, dt_size(r)), dt_size(r)};
    dt_write(r, b.data);
    dt_free(r);
    return b;
}

typedef struct { int cpus; uint64_t mb; const char *args; bool sip; unsigned slide; uint64_t id; } settings;

static settings setting(int i) {
    static const char *const args[] = {"serial=0", "-v serial=3", "-restore -noprogress wdt=-1", "amfi_get_out_of_my_way=1 cs_enforcement_disable=1", ""};
    return (settings){1 + i % 8, 1024 + 512ull * (unsigned)(i % 5), args[i % 5], i % 3 == 0, 1 + (unsigned)i % 15, 0x1000 + (unsigned)i};
}

/* What a VM finds in its memory. LIST: 0 Apple's, 1 the shared file, 2 shortened in this VM's own copy of the kernel. */
static uint8_t *vm_memory(blob kernel, blob tree, settings s, int list, machine *m, boot_layout *l) {
    static uint8_t trust[3000], disk[5000];
    memset(trust, 0xaa, sizeof trust), memset(disk, 0xbb, sizeof disk);
    *m = (machine){.ram_base = 0x40000000, .ram_size = s.mb << 20, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000, .gicr_size = 0x20000ull * (unsigned)s.cpus, .uart = 0x09000000,
                   .rtc = 0x09010000, .cpus = s.cpus, .timebase = 1000000000, .minimal_tree = 1, .soc = 0x08000000};
    boot_inputs in = {.kernel = kernel, .devicetree = tree, .trustcache = {trust, sizeof trust}, .ramdisk = {disk, sizeof disk}, .bootargs = s.args, .sip_flags = s.sip ? 0 : 0xfff,
                      .slide_blocks = s.slide, .machine_id = s.id};
    for (size_t i = 0; i < sizeof in.seed; i++) in.seed[i] = (uint8_t)(i * 7 + s.id);
    if (list != 2 && places) in.sites = places, in.nsites = nplaces;
    uint8_t *ram = mmap(NULL, m->ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    assert(ram != MAP_FAILED);
    if (boot_place(m, &in, ram, l)) fprintf(stderr, "%s\n", l->error), exit(1);
    uint8_t *k = ram + (l->kc_pa - m->ram_base);
    if (in.sites) {
        int fd = open(placed_file, O_RDONLY);
        assert(mmap(k, l->kc_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0) == k);
        close(fd);
    }
    if (list == 1) {
        const char *wrong = list_map(kernel, list_path, k);
        if (wrong) fprintf(stderr, "%s\n", wrong), exit(1);
    } else if (list == 2) {
        char own[160];
        list_size size;
        snprintf(own, sizeof own, "%s/own-%d", folder, getpid());
        assert(!list_make(kernel, k, own, &size));
        blob f = slurp(own);
        memcpy(k + list_at, f.data, list_room);
        munmap(f.data, f.len);
        unlink(own);
    }
    return ram;
}

static uint64_t sum(const uint8_t *p, size_t n) {
    uint64_t h = 14695981039346656037ull, v;
    for (size_t i = 0; i + 8 <= n; i += 8) memcpy(&v, p + i, 8), h = (h ^ v) * 1099511628211ull;
    return h;
}

/* One VM: its memory has to be the same with the shared file and without. Then it writes over its kernel and its list, as a guest may. */
static void one_vm(blob kernel, blob tree, int i) {
    settings s = setting(i);
    machine m, m2;
    boot_layout l, l2;
    uint8_t *with = vm_memory(kernel, tree, s, 1, &m, &l), *without = vm_memory(kernel, tree, s, 2, &m2, &l2);
    uint64_t used = l.ramdisk_pa + 0x4000 - m.ram_base;
    assert(l.kc_va == l2.kc_va && l.dt_pa == l2.dt_pa && l.ramdisk_pa == l2.ramdisk_pa && l.nsites == l2.nsites && !memcmp(with, without, used));
    if (sum(with + used, 64 << 20) != sum(without + used, 64 << 20)) assert(!"memory behind the kernel differs");
    uint8_t *k = with + (l.kc_pa - m.ram_base);
    memset(k + list_at, 0x5a ^ i, list_room);
    memset(k, 0x5a ^ i, 0x4000);
    usleep(20000);
    for (uint64_t at = 0; at < list_room; at++) assert(k[list_at + at] == (0x5a ^ i));
    munmap(with, m.ram_size), munmap(without, m2.ram_size);
}

static void files_are(uint64_t list, uint64_t placed) {
    blob a = slurp(list_path), b = slurp(placed_file);
    assert(sum(a.data, a.len) == list && sum(b.data, b.len) == placed);
    munmap(a.data, a.len), munmap(b.data, b.len);
}

int main(int argc, char **argv) {
    blob kernel = argc > 2 ? slurp(argv[1]) : make_kernel(), tree = argc > 2 ? slurp(argv[2]) : make_tree();
    assert(mkdtemp(folder));
    char name[64], other[64];
    machine m;
    boot_layout l;
    uint8_t *ram = vm_memory(kernel, tree, setting(0), 0, &m, &l), *k = ram + (l.kc_pa - m.ram_base);
    snprintf(placed_file, sizeof placed_file, "%s/placed", folder);
    int fd = open(placed_file, O_WRONLY | O_CREAT, 0444);
    for (uint64_t at = 0; at < l.kc_size;) {
        ssize_t n = write(fd, k + at, l.kc_size - at);
        assert(n > 0);
        at += (uint64_t)n;
    }
    close(fd);
    nplaces = l.nsites;
    places = calloc((size_t)nplaces + 1, sizeof *places);
    for (int i = 0; i < nplaces; i++) places[i] = (uint32_t)(l.site_va[i] - l.kc_va);

    assert(list_name(kernel, name));
    snprintf(list_path, sizeof list_path, "%s/%s", folder, name);
    uint8_t *copy = malloc(l.kc_size);
    memcpy(copy, k, l.kc_size);
    assert(!strcmp(list_map(kernel, list_path, k), "the shorter list isn't there") && !memcmp(copy, k, l.kc_size));
    list_size size;
    assert(!list_make(kernel, k, list_path, &size) && size.bytes < size.was && !memcmp(copy, k, l.kc_size));
    assert(!list_map(kernel, list_path, k));
    uint64_t first = 0, last = 0;
    for (uint64_t at = 0; at < l.kc_size; at++)
        if (k[at] != copy[at]) first = first ?: at, last = at;
    struct stat st;
    assert(!stat(list_path, &st) && (st.st_mode & 0777) == 0444);
    list_room = (uint64_t)st.st_size - 0x4000;
    fd = open(list_path, O_RDONLY);
    assert(pread(fd, &list_at, 8, (off_t)list_room + 96) == 8 && list_at <= first);
    close(fd);
    assert(last < list_at + list_room && strlen((char *)k + list_at) == size.bytes && strlen((char *)copy + list_at) == size.was);
    for (int i = 3; i < argc && i < 5; i++) {
        FILE *f = fopen(argv[i], "wb");
        size_t n = i == 3 ? size.was : size.bytes;
        assert(f && fwrite((i == 3 ? copy : k) + list_at, 1, n, f) == n && !fclose(f));
    }
    if (argc < 3) {
        const char *text = (char *)k + list_at;
        assert(strstr(text, "IOHIDFamily") && strstr(text, "<key>Any</key>") && strstr(text, "AppleTopCaseDriverV2") && strstr(text, "IOPCIDevice"));
        assert(!strstr(text, "IOUSBHostInterface") && !strstr(text, "Built in") && !strstr(text, "<key>Hid</key>") && !strstr(text, "CFBundleName"));
    }
    printf("list %zu bytes, Apple's %zu\n", size.bytes, size.was);

    blob a = slurp(list_path), b = slurp(placed_file);
    uint64_t list_sum = sum(a.data, a.len), placed_sum = sum(b.data, b.len);
    for (int i = 0; i < 4; i++) one_vm(kernel, tree, i), files_are(list_sum, placed_sum);
    for (int i = 0; i < VMS; i++)
        if (!fork()) one_vm(kernel, tree, i), _exit(0);
    for (int i = 0, how; i < VMS; i++) assert(wait(&how) > 0 && WIFEXITED(how) && !WEXITSTATUS(how));
    files_are(list_sum, placed_sum);

    /* Another kernel, even with one bit of its header changed, never gets this file. */
    blob changed = {malloc(kernel.len), kernel.len};
    memcpy(changed.data, kernel.data, kernel.len);
    changed.data[32 + 20] ^= 1;
    assert(list_name(changed, other) && strcmp(name, other));
    memcpy(k, copy, l.kc_size);
    assert(list_map(changed, list_path, k) && !memcmp(copy, k, l.kc_size));
    /* Nor is a file of other rules, a short one or a broken one used. */
    char bad[128];
    snprintf(bad, sizeof bad, "%s/bad", folder);
    for (int how = 0; how < 3; how++) {
        fd = open(bad, O_RDWR | O_CREAT | O_TRUNC, 0600);
        assert(write(fd, a.data, how == 0 ? a.len - 0x4000 : a.len) > 0);
        if (how == 1) assert(pwrite(fd, "1", 1, (off_t)list_room) == 1);
        if (how == 2) assert(pwrite(fd, "\xff\xff", 2, (off_t)list_room + 64) == 2);
        close(fd);
        assert(list_map(kernel, bad, k) && !memcmp(copy, k, l.kc_size));
    }
    for (size_t n = 0; n < 700; n += 3) list_name((blob){kernel.data, n}, other);
    unlink(bad), unlink(list_path), unlink(placed_file), rmdir(folder);
    printf("list tests passed, %d VMs\n", 4 + VMS);
    return 0;
}

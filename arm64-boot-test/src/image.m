#import "base.h"
#import "image.h"
#include "own.h"
#include "shorten.h"
#include "../old/place.h"
#if __arm64__
#include "../old/machine.h"
#endif
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

machine plain_machine(int cpus) {
    return (machine){.ram_base = 0x40000000, .ram_size = 4ull << 30, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000,
                 .gicr_size = 0x20000ull * (unsigned)cpus, .uart = 0x09000000, .rtc = 0x09010000, .cpus = cpus, .timebase = 1000000000, .minimal_tree = 1, .soc = 0x08000000};
}

int prepare(NSString *program) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *disk = in_cache(@"own-ramdisk.raw"), *at = temporary(@"own");
    NSData *code = [NSData dataWithContentsOfFile:program];
    uint8_t hash[20];
    blob b = {(uint8_t *)code.bytes, code.length}, cache = map_file(@"trustcache.raw");
    if (!code || code_hash(b, hash)) return fprintf(stderr, "error: %s isn't a signed program\n", program.UTF8String), 1;
    blob list = trust_add(cache, hash);
    if (!list.data) return fprintf(stderr, "error: the trust cache can't be read\n"), 1;
    [[NSData dataWithBytesNoCopy:list.data length:list.len] writeToFile:in_cache(@"own-trustcache.raw") atomically:YES];
    unlink(disk.fileSystemRepresentation);
    if (copyfile(in_cache(@"ramdisk.raw").fileSystemRepresentation, disk.fileSystemRepresentation, NULL, COPYFILE_CLONE | COPYFILE_ALL))
        return fprintf(stderr, "error: the disk can't be copied: %s\n", strerror(errno)), 1;
    chmod(disk.fileSystemRepresentation, 0644);
    [fm createDirectoryAtPath:at withIntermediateDirectories:YES attributes:nil error:nil];
    if (run_tool(@[@"/usr/bin/hdiutil", @"attach", @"-quiet", @"-nobrowse", @"-noverify", @"-imagekey", @"diskimage-class=CRawDiskImage", @"-mountpoint", at, disk], NULL))
        return fprintf(stderr, "error: the disk can't be opened\n"), 1;
    for (NSString *d in @[@"System/Volumes/Data", @"Volumes", @"usr/local/uvm"])
        [fm createDirectoryAtPath:[at stringByAppendingPathComponent:d] withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *first = [at stringByAppendingPathComponent:@"sbin/launchd"], *kept = [first stringByAppendingString:@".apple"];
    int bad = rename(first.fileSystemRepresentation, kept.fileSystemRepresentation) ||
              copyfile(program.fileSystemRepresentation, first.fileSystemRepresentation, NULL, COPYFILE_DATA) ||
              chmod(first.fileSystemRepresentation, 0755);
    if (bad) fprintf(stderr, "error: the disk can't be changed: %s\n", strerror(errno));
    if (run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", at], NULL) && run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", @"-force", at], NULL))
        return fprintf(stderr, "error: the disk can't be closed\n"), 1;
    if (!bad) {
        printf("first process");
        for (int i = 0; i < 20; i++) printf("%s%02x", i ? "" : " ", hash[i]);
        printf(", %u trusted programs\n", *(uint32_t *)(map_file(@"own-trustcache.raw").data + 20));
    }
    return bad;
}

static NSString *list_file(blob kernel) {
    char name[64];
    return kernel.data && list_name(kernel, name) ? in_cache(@(name)) : nil;
}

#define PLACES 16 /* words of kernel-places.raw before the key calls */
#define PLACED 24 /* goes up with every change to what the prepared kernel holds or to these words */
#define PLACED_WORD (0x75760000 | PLACED) /* the last of them. No earlier uvm wrote it, and no place in a kernel is that large */

bool kernel_prepared(void) {
    blob words = map_file(@"kernel-places.raw");
    bool is = words.len >= 4 * PLACES && ((const uint32_t *)words.data)[PLACES - 1] == PLACED_WORD && !access(in_cache(@"kernel-placed.raw").fileSystemRepresentation, R_OK);
    if (words.data) munmap((void *)words.data, words.len);
    return is;
}

static int kernel_make(void);
int prepare_kernel(void) {
    NSString *kind = [NSString stringWithFormat:@"places %d %s%s%s", PLACED, getenv("UVM_SPARE") ?: "", getenv("UVM_SIGNATURES") ?: "", getenv("UVM_OWN_REGISTERS") ? " own" : getenv("UVM_ORDER_EACH_TIME") ? " each" : ""];
    NSMutableArray *files = [@[own_file()] mutableCopy];
    for (NSString *n in @[@"kernel.raw", @"devicetree.raw", @"trustcache.raw", @"ramdisk.raw", @"kernel-placed.raw", @"kernel-places.raw"]) [files addObject:in_cache(n)];
    NSString *list = list_file(map_file(@"kernel.raw"));
    if (list) [files addObject:list];
    if (as_before(@"kernel", files, kind)) return 0;
    int bad = kernel_make();
    if (!bad) remember(@"kernel", files, kind);
    return bad;
}

/* A start without the shorter list is only slower, so this never fails. */
static void make_list(blob kernel, const uint8_t *placed) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *n in [fm contentsOfDirectoryAtPath:in_cache(@"") error:nil])
        if ([n hasPrefix:@"kernel-list-"]) [fm removeItemAtPath:in_cache(n) error:nil];
    NSString *list = list_file(kernel);
    list_size size;
    if (!list || list_make(kernel, placed, list.fileSystemRepresentation, &size)) printf("note this kernel's list of drivers stays as it is\n");
    else printf("list of drivers %zu bytes, Apple's %zu\n", size.bytes, size.was);
}

static bool has_ssbs(void) {
    int has = 1;
    size_t n = sizeof has;
    return sysctlbyname("hw.optional.arm.FEAT_SSBS", &has, &n, NULL, 0) || has;
}

static void intel_programs(uint8_t *ram, const boot_layout *l) {
#if __arm64__
    int i = 0, spares = sizeof spare_registers / sizeof *spare_registers;
    if (l->nown && !old_machine && !getenv("UVM_ORDER_EACH_TIME")) {
        while (i < spares && !register_kept(spare_registers[i])) i++;
        if (i == spares || !order_kept(ram, l, spare_registers[i])) printf("note system calls of Intel programs are slow with this kernel, %d\n", i);
    }
#endif
    without_own_registers(ram, l);
}

static int kernel_make(void) {
    machine m = plain_machine(1);
    boot_inputs in = {.kernel = map_file(@"kernel.raw"), .devicetree = map_file(@"devicetree.raw"), .trustcache = map_file(@"trustcache.raw"),
                      .ramdisk = map_file(@"ramdisk.raw"), .bootargs = "", .ramdisk_elsewhere = true};
    if (!in.kernel.data || !in.devicetree.data || !in.trustcache.data || !in.ramdisk.data) return 1;
    boot_layout l;
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    old_machine = old_kernel(in_cache(@"kernel.raw").fileSystemRepresentation);
#if __arm64__
    if (old_machine) old_registers();
#endif
    if (ram == MAP_FAILED || (old_machine ? old_boot_place : boot_place)(&m, &in, ram, &l)) return fprintf(stderr, "error: the kernel can't be prepared\n"), 1;
    if (old_machine && l.darwin < 2004 && !old_swaps_taken && !strcmp(getenv("SCREEN") ?: "", "metal"))
        return fprintf(stderr, "error: the borrowed graphics driver isn't the one that this kernel's shorter records for pictures were made to fit\n"), 1;
    if (l.darwin / 100 == 20 && strcmp(getenv("UVM_SIGNATURES") ?: "", "stop") && !wrong_signature_ends_program(ram + (l.kc_pa - m.ram_base), l.kc_size))
        printf("note a wrong signature of a pointer in one program stops this kernel\n");
    if (!has_ssbs()) without_ssbs(ram, &l);
    if (!getenv("UVM_OWN_REGISTERS")) intel_programs(ram, &l);
#if __arm64__
    if (!old_machine && l.darwin / 100 == 20) no_idle_pictures(ram + (l.kc_pa - m.ram_base), l.kc_size);
    const uint32_t kept = CHIP_REG(3, 3, 13, 0, 7);
    if (!old_machine && l.darwin / 100 == 20 && !(register_kept(kept) && vm_answer_switch(ram + (l.kc_pa - m.ram_base), l.kc_size, kept))) printf("note programs of this kernel can't switch their runnable memory\n");
#endif
    uint32_t places[PLACES + MAX_SITES] = {l.sleep_va ? (uint32_t)(l.sleep_va - l.kc_va) : 0, l.sleep_ms, l.root_check_va ? (uint32_t)(l.root_check_va - l.kc_va) : 0,
                                      l.halt_va ? (uint32_t)(l.halt_va - l.kc_va) : 0, 0};
    for (int i = 0; i < 3; i++) places[4 + i] = l.storage_va[i] ? (uint32_t)(l.storage_va[i] - l.kc_va) : 0;
    places[7] = l.variant_va ? (uint32_t)(l.variant_va - l.kc_va) : 0;
    places[9] = (uint32_t)l.darwin;
    places[10] = l.release_type_va ? (uint32_t)(l.release_type_va - l.kc_va) : 0;
    places[8] = l.page_check_va ? (uint32_t)(l.page_check_va - l.kc_va) : 0;
    for (int i = 0; i < 2; i++) places[11 + i] = l.console_va[i] ? (uint32_t)(l.console_va[i] - l.kc_va) : 0;
    places[13] = l.clock_va ? (uint32_t)(l.clock_va - l.kc_va) : 0;
    places[14] = l.counted_va ? (uint32_t)(l.counted_va - l.kc_va) : 0;
    places[PLACES - 1] = PLACED_WORD;
    for (int i = 0; i < l.nsites; i++) places[PLACES + i] = (uint32_t)(l.site_va[i] - l.kc_va);
    NSData *k = [NSData dataWithBytesNoCopy:ram + (l.kc_pa - m.ram_base) length:l.kc_size freeWhenDone:NO];
    BOOL ok = [k writeToFile:in_cache(@"kernel-placed.raw") atomically:YES] &&
              [[NSData dataWithBytes:places length:(NSUInteger)(PLACES + l.nsites) * 4] writeToFile:in_cache(@"kernel-places.raw") atomically:YES];
    if (ok) make_list(in.kernel, ram + (l.kc_pa - m.ram_base));
    munmap(ram, m.ram_size);
    return !ok;
}

static NSMutableArray<NSString *> *more_trust;

void also_trust(NSString *disk) {
    NSString *list = [disk stringByAppendingString:@".trust"];
    if (access(list.fileSystemRepresentation, R_OK)) return;
    more_trust = more_trust ?: [NSMutableArray array];
    [more_trust addObject:list];
}

/* Off until starts with it were measured on a Mac. */
#define SHORT_LIST false

typedef struct { bool short_list, own, sleep, base, base_disk, graphics, fine, sip, key_storage, clock_now, counted_twice, check_pages, launchd_tells, plain; uint16_t storage_ms; } words_given;

static NSString *take_words(NSString *args, NSMutableString *tree, words_given *g) {
    NSMutableArray *rest = [NSMutableArray array];
    for (NSString *w in [args componentsSeparatedByString:@" "]) {
        if ([w isEqual:@"-restore"] && [args containsString:@"+no-restore"]) continue;
        if ([w isEqual:@"+short-list"]) g->short_list = true;
        else if ([w isEqual:@"+apple-list"]) g->short_list = false;
        else if ([w isEqual:@"+own"]) g->own = true;
        else if ([w isEqual:@"+sleep"]) g->sleep = true;
        else if ([w isEqual:@"+sip"]) g->sip = true;
        else if ([w isEqual:@"+check-pages"]) g->check_pages = true;
        else if ([w isEqual:@"+launchd-tells"]) g->launchd_tells = true;
        else if ([w isEqual:@"+base"]) g->base = true;
        else if ([w isEqual:@"+base-disk"]) g->base_disk = true;
        else if ([w isEqual:@"+gfx"]) g->graphics = true;
        else if ([w isEqual:@"+fine"]) g->fine = true;
        else if ([w isEqual:@"+plain"]) g->plain = true;
        else if ([w isEqual:@"+key-storage"]) g->key_storage = true;
        else if ([w isEqual:@"+clock-now"]) g->clock_now = true;
        else if ([w isEqual:@"+counted-twice"]) g->counted_twice = true;
        else if ([w isEqual:@"+no-storage"]) g->storage_ms = 50;
        else if ([w isEqual:@"+no-storage-slowly"]) g->storage_ms = 45000; /* under emulation */
        else if ([w hasPrefix:@"+"] && [w containsString:@"="]) [tree appendFormat:@" %@", [w substringFromIndex:1]];
        else if (![w hasPrefix:@"+"]) [rest addObject:w];
    }
    return [rest componentsJoinedByString:@" "];
}

static int map_over(uint8_t *at, size_t len, NSString *path, off_t from) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    void *got = fd < 0 ? MAP_FAILED : mmap(at, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, from);
    if (got == MAP_FAILED) fprintf(stderr, "error: %s can't be mapped: %s\n", path.lastPathComponent.UTF8String, strerror(errno));
    close(fd);
    return got == MAP_FAILED ? -1 : 0;
}

static NSString *base_path;

NSString *base_image(void) { return base_path ?: in_cache(@"base.img"); }

void use_base(NSString *path) { base_path = path; }

uint64_t base_size(void) {
    struct stat st;
    return stat(base_image().fileSystemRepresentation, &st) || st.st_size <= 2 * VOLUME_AT ? 0 : (uint64_t)st.st_size - 2 * VOLUME_AT;
}

bool make_room(machine *m, const char *args) {
    bool base = [[@(args) componentsSeparatedByString:@" "] containsObject:@"+base"];
    if (base) m->ram_size += (base_size() + 0x1ffffff) & ~0x1ffffffull;
    return base;
}

double load_ms[3];

int load(const machine *m, const char *all_args, unsigned slide, uint64_t machine_id, bool map_disk, bool map_kernel, uint8_t **ram, boot_layout *l) {
    load_ms[0] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6;
    NSMutableString *tree = [NSMutableString string];
    words_given g = {.short_list = SHORT_LIST};
    const char *args = take_words(@(all_args), tree, &g).UTF8String;
    NSString *disk = g.own ? @"own-ramdisk.raw" : @"ramdisk.raw";
    boot_inputs in = {.kernel = map_file(@"kernel.raw"), .devicetree = map_file(@"devicetree.raw"),
                      .trustcache = map_file(g.base || g.base_disk ? @"base-trust.raw" : g.own ? @"own-trustcache.raw" : @"trustcache.raw"),
                      .bootargs = args, .sip_flags = g.sip ? 0 : 0xfff, .slide_blocks = slide, .machine_id = machine_id, .ramdisk_elsewhere = map_disk || g.base,
                      .graphics = g.graphics, .fine = g.fine, .key_storage = g.key_storage, .clock_now = g.clock_now, .tree_values = tree.UTF8String};
    NSString *volume = [NSString stringWithContentsOfFile:in_cache(@"base-volume.txt") encoding:NSUTF8StringEncoding error:nil];
    if ((g.base || g.base_disk) && (!volume || !base_size())) return fprintf(stderr, "error: the base is missing\n"), -1;
    if (g.base_disk) in.root_volume = volume.UTF8String;
    else if (g.base) in.ramdisk.len = base_size();
    else in.ramdisk = map_file(disk);
    blob sites = map_kernel ? map_file(@"kernel-places.raw") : (blob){NULL, 0};
    const uint32_t *places = (const uint32_t *)sites.data;
    if (map_kernel && sites.len < 4 * PLACES) return fprintf(stderr, "error: the prepared kernel is missing\n"), -1;
    if (map_kernel) {
        in.sleep_at = places[0], in.sleep_ms = places[1], in.root_check_at = places[2], in.halt_at = places[3];
        memcpy(in.storage_at, places + 4, sizeof in.storage_at);
        in.variant_at = places[7];
        in.page_check_at = places[8];
        in.darwin = (int)places[9];
        in.release_type_at = places[10];
        memcpy(in.console_at, places + 11, sizeof in.console_at);
        in.clock_at = places[13];
        in.counted_at = places[14];
        in.sites = places + PLACES;
        in.nsites = (int)(sites.len / 4) - PLACES;
    }
    if (!in.kernel.data || !in.devicetree.data || !in.trustcache.data || (!in.ramdisk.len && !g.base_disk)) {
        fprintf(stderr, "run \"fetch\" first\n");
        return -1;
    }
    for (NSString *p in more_trust)
        if (!(in.trustcache = trust_merge(in.trustcache, map_file(p))).data) return fprintf(stderr, "error: %s can't be read\n", p.UTF8String), -1;
    for (NSString *p in [@(getenv("UVM_TRUST") ?: "") componentsSeparatedByString:@":"])
        if (p.length && !(in.trustcache = trust_merge(in.trustcache, map_file(p))).data) return fprintf(stderr, "error: %s can't be read\n", p.UTF8String), -1;
    arc4random_buf(in.seed, sizeof in.seed);
#if __arm64__
    if (old_machine && !map_kernel) old_registers();
#endif
    load_ms[1] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6;
    *ram = mmap(NULL, m->ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    if (*ram == MAP_FAILED) return -1;
    if ((old_machine ? old_boot_place : boot_place)(m, &in, *ram, l)) {
        fprintf(stderr, "error: %s\n", l->error);
        return -1;
    }
    load_ms[2] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6;
    if (map_kernel && map_over(*ram + (l->kc_pa - m->ram_base), l->kc_size, in_cache(@"kernel-placed.raw"), 0)) return -1;
    if (map_kernel && g.short_list) {
        NSString *list = list_file(in.kernel);
        const char *wrong = list ? list_map(in.kernel, list.fileSystemRepresentation, *ram + (l->kc_pa - m->ram_base)) : "this kernel has no list of drivers";
        printf("list_of_drivers %s\n", wrong ?: "short");
    }
    uint32_t *wait = (uint32_t *)(*ram + (l->sleep_va - l->virt_base));
    if (!l->sleep_va) printf("note the wait after each nonce slot wasn't found in this kernel\n");
    else if (!g.sleep) *wait &= ~(0xffffu << 5);
    if (g.base_disk && !l->root_check_va) printf("note the check of the root disk wasn't found in this kernel\n");
    else if (g.base_disk) *(uint32_t *)(*ram + (l->root_check_va - l->virt_base)) = 0xd503201f;
    for (NSString *words in [@(getenv("UVM_SKIP") ?: "") componentsSeparatedByString:@"|"]) {
        uint64_t at[8];
        int n = words.length ? lab_branches(in.kernel.data, in.kernel.len, words.UTF8String, at, 8) : 0;
        if (words.length) printf("skip \"%s\": %d\n", words.UTF8String, n);
        for (int i = 0; i < n; i++) printf("  at %#llx\n", at[i]), *(uint32_t *)(*ram + (l->kc_va + at[i] - l->virt_base)) = 0xd503201f;
    }
    for (NSString *words in [@(getenv("UVM_JUMP") ?: "") componentsSeparatedByString:@"|"]) {
        uint32_t always;
        uint64_t at = words.length ? lab_jump(in.kernel.data, in.kernel.len, words.UTF8String, &always) : 0;
        if (words.length) printf("skip \"%s\" at %#llx\n", words.UTF8String, at);
        if (at) *(uint32_t *)(*ram + (l->kc_va + at - l->virt_base)) = always;
    }
    for (NSString *pair in [@(getenv("UVM_WORDS") ?: "") componentsSeparatedByString:@","]) {
        unsigned long long at, w;
        if (sscanf(pair.UTF8String, "%llx:%llx", &at, &w) != 2) continue;
        uint32_t *p = (uint32_t *)(*ram + (l->kc_va + at - 0xfffffe0007004000 - l->virt_base));
        printf("word at %#llx: %08x, now %08llx\n", at, *p, w), *p = (uint32_t)w;
    }
    const char *nan = getenv("UVM_NAN");
    bool wanted = nan ? *nan != '0' : l->darwin >= 2700, compared = wanted && !g.check_pages && numbers_compared(*ram, l);
    if (!g.check_pages && !compared && !pages_unchecked(*ram, l)) printf("note the check of signed pages wasn't found in this kernel\n");
    if (wanted && !g.check_pages && !compared) printf("note the check of signed pages looks different in this kernel, so Intel programs take NaN for equal to every number\n");
    if (g.plain && !screen_can_open(*ram, l)) printf("note where the kernel switches its console wasn't found, so a screen can't be opened\n");
    if (!has_ssbs() && without_ssbs(*ram, l)) printf("note this processor lacks a bit that the kernel expects, in %d places\n", l->nssbs);
    if (!map_kernel && !getenv("UVM_OWN_REGISTERS")) intel_programs(*ram, l);
    if (l->darwin && l->darwin < 2500 && !g.base_disk && !g.launchd_tells && !is_restore_system(*ram, l)) printf("note the kernel's kind of release wasn't found\n");
    if (g.storage_ms && !storage_answers_late(*ram, l, g.storage_ms)) printf("note the key store's storage wasn't found in this kernel\n");
    if (g.clock_now && !clock_waits_no_second(*ram, l)) printf("note the clock driver's wait for network cards wasn't found in this kernel\n");
    if (g.graphics && !g.counted_twice) pictures_counted_once(*ram, l);
    if (!l->halt_va) printf("note the kernel's halt wasn't found, so the VM doesn't see its shutdown\n");
    else *(uint32_t *)(*ram + (l->halt_va - l->virt_base)) = 0xd4000002 | HALTED << 5;
    if (g.base) return map_over(*ram + (l->ramdisk_pa - m->ram_base), in.ramdisk.len, base_image(), VOLUME_AT);
    return map_disk && in.ramdisk.len ? map_over(*ram + (l->ramdisk_pa - m->ram_base), in.ramdisk.len, in_cache(disk), 0) : 0;
}

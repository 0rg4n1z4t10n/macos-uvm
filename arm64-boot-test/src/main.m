#import "base.h"
#include "dt.h"
#include "own.h"
#ifdef __arm64__
#include "hv.h"
#endif
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef VERSION
#define VERSION "dev"
#endif

static const char *BASE_ARGS = "-restore -noprogress -nobsdmgroot";
#define OWN_ARGS "uvm.net=0 uvm.disks=0"
#define FIRST_COMMAND "{\"op\":\"exec\",\"argv\":[\"/bin/echo\",\"hello from macOS\"]}"


#ifdef __arm64__
static NSString *clock_file(void) { return [cache_dir() stringByAppendingPathComponent:@"clock.txt"]; }

uint64_t guest_clock_rate(void) {
    uint64_t hz = (uint64_t)[NSString stringWithContentsOfFile:clock_file() encoding:NSUTF8StringEncoding error:nil].longLongValue;
    if (!hz) __asm__("mrs %0, cntfrq_el0" : "=r"(hz));
    return hz;
}

void save_guest_clock_rate(uint64_t hz) {
    [[NSString stringWithFormat:@"%llu", hz] writeToFile:clock_file() atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

#endif

static int usage(void) {
    fprintf(stderr, "usage: uvm-boot-test report | probe | fetch [URL] | tree [NODE] | prepare PROGRAM | clean\n"
                    "       uvm-boot-test boot [--log] [--cpus N] [--memory MB] [--seconds N] [--check-us N] [--args \"BOOT ARGS\"]\n"
                    "                          [--process-keys] [--full-tree] [--map-disk] [--map-kernel] [--command] [--show]\n"
                    "       uvm-boot-test plan                         what each line of the report starts\n"
                    "       uvm-boot-test place DIR CPUS [BOOT ARGS]   write the loaded memory for QEMU's virt machine\n");
    return 64;
}

/* A copy of the recovery disk with PROGRAM as its first process, and a trust cache that lists it. */
static int prepare(NSString *program) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *disk = in_cache(@"own-ramdisk.raw"), *at = [NSTemporaryDirectory() stringByAppendingPathComponent:@"uvm-own"];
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

static machine plain_machine(int cpus);

/* The kernel as it lies in the guest's memory, so that a start can map it in place of unpacking it. */
static int prepare_kernel(void) {
    machine m = plain_machine(1);
    boot_inputs in = {.kernel = map_file(@"kernel.raw"), .devicetree = map_file(@"devicetree.raw"), .trustcache = map_file(@"trustcache.raw"),
                      .ramdisk = map_file(@"ramdisk.raw"), .bootargs = "", .ramdisk_elsewhere = true};
    if (!in.kernel.data || !in.devicetree.data || !in.trustcache.data || !in.ramdisk.data) return 1;
    boot_layout l;
    uint8_t *ram = mmap(NULL, m.ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    if (ram == MAP_FAILED || boot_place(&m, &in, ram, &l)) return fprintf(stderr, "error: the kernel can't be prepared\n"), 1;
    uint32_t sites[MAX_SITES];
    for (int i = 0; i < l.nsites; i++) sites[i] = (uint32_t)(l.site_va[i] - l.kc_va);
    NSData *k = [NSData dataWithBytesNoCopy:ram + (l.kc_pa - m.ram_base) length:l.kc_size freeWhenDone:NO];
    BOOL ok = [k writeToFile:in_cache(@"kernel-placed.raw") atomically:YES] &&
              [[NSData dataWithBytes:sites length:(NSUInteger)l.nsites * 4] writeToFile:in_cache(@"kernel-sites.raw") atomically:YES];
    munmap(ram, m.ram_size);
    return !ok;
}

typedef struct { bool own, sleep, base, base_disk; } words_given;

/* Words that start with + are for the loader: +own starts the prepared RAM disk, +base the base, mapped as a RAM disk, +base-disk the base on a disk device, +node/property=number sets a value in the device tree. */
static NSString *take_words(NSString *args, NSMutableString *tree, words_given *g) {
    NSMutableArray *rest = [NSMutableArray array];
    for (NSString *w in [args componentsSeparatedByString:@" "]) {
        if ([w isEqual:@"+own"]) g->own = true;
        else if ([w isEqual:@"+sleep"]) g->sleep = true;
        else if ([w isEqual:@"+base"]) g->base = true;
        else if ([w isEqual:@"+base-disk"]) g->base_disk = true;
        else if ([w hasPrefix:@"+"]) [tree appendFormat:@" %@", [w substringFromIndex:1]];
        else [rest addObject:w];
    }
    return [rest componentsJoinedByString:@" "];
}

static int map_over(uint8_t *at, size_t len, NSString *name, off_t from) {
    int fd = open(in_cache(name).fileSystemRepresentation, O_RDONLY);
    void *got = fd < 0 ? MAP_FAILED : mmap(at, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, from);
    if (got == MAP_FAILED) fprintf(stderr, "error: %s can't be mapped: %s\n", name.UTF8String, strerror(errno));
    close(fd);
    return got == MAP_FAILED ? -1 : 0;
}

/* The base's one volume without the partition table around it. */
#define VOLUME_AT (1 << 20)

static uint64_t base_size(void) {
    struct stat st;
    return stat(in_cache(@"base.img").fileSystemRepresentation, &st) || st.st_size <= 2 * VOLUME_AT ? 0 : (uint64_t)st.st_size - 2 * VOLUME_AT;
}

/* Memory for the machine that also holds the disk, if the words ask for that. The guest counts it as its own. */
static bool make_room(machine *m, const char *args) {
    bool base = [[@(args) componentsSeparatedByString:@" "] containsObject:@"+base"];
    if (base) m->ram_size += (base_size() + 0x1ffffff) & ~0x1ffffffull;
    return base;
}

static int load(const machine *m, const char *all_args, unsigned slide, bool map_disk, bool map_kernel, uint8_t **ram, boot_layout *l) {
    NSMutableString *tree = [NSMutableString string];
    words_given g = {0};
    const char *args = take_words(@(all_args), tree, &g).UTF8String;
    NSString *disk = g.own ? @"own-ramdisk.raw" : @"ramdisk.raw";
    boot_inputs in = {.kernel = map_file(@"kernel.raw"), .devicetree = map_file(@"devicetree.raw"),
                      .trustcache = map_file(g.base || g.base_disk ? @"base-trust.raw" : g.own ? @"own-trustcache.raw" : @"trustcache.raw"),
                      .bootargs = args, .sip_flags = 0xfff, .slide_blocks = slide, .ramdisk_elsewhere = map_disk || g.base,
                      .tree_values = tree.UTF8String};
    NSString *volume = [NSString stringWithContentsOfFile:in_cache(@"base-volume.txt") encoding:NSUTF8StringEncoding error:nil];
    if ((g.base || g.base_disk) && (!volume || !base_size())) return fprintf(stderr, "error: the base is missing\n"), -1;
    if (g.base_disk) in.root_volume = volume.UTF8String;
    else if (g.base) in.ramdisk.len = base_size();
    else in.ramdisk = map_file(disk);
    blob sites = map_kernel ? map_file(@"kernel-sites.raw") : (blob){NULL, 0};
    if (map_kernel && !sites.data) return fprintf(stderr, "error: the prepared kernel is missing\n"), -1;
    in.sites = (const uint32_t *)sites.data;
    in.nsites = (int)(sites.len / 4);
    if (!in.kernel.data || !in.devicetree.data || !in.trustcache.data || (!in.ramdisk.len && !g.base_disk)) {
        fprintf(stderr, "run \"fetch\" first\n");
        return -1;
    }
    arc4random_buf(in.seed, sizeof in.seed);
    *ram = mmap(NULL, m->ram_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
    if (*ram == MAP_FAILED) return -1;
    if (boot_place(m, &in, *ram, l)) {
        fprintf(stderr, "error: %s\n", l->error);
        return -1;
    }
    if (map_kernel && map_over(*ram + (l->kc_pa - m->ram_base), l->kc_size, @"kernel-placed.raw", 0)) return -1;
    uint32_t *wait = (uint32_t *)(*ram + (l->sleep_va - l->virt_base));
    if (!l->sleep_va) printf("note the wait after each nonce slot wasn't found in this kernel\n");
    else if (!g.sleep) *wait &= ~(0xffffu << 5);
    if (g.base_disk && !l->root_check_va) printf("note the check of the root disk wasn't found in this kernel\n");
    else if (g.base_disk) *(uint32_t *)(*ram + (l->root_check_va - l->virt_base)) = 0xd503201f;
    if (g.base) return map_over(*ram + (l->ramdisk_pa - m->ram_base), in.ramdisk.len, @"base.img", VOLUME_AT);
    return map_disk && in.ramdisk.len ? map_over(*ram + (l->ramdisk_pa - m->ram_base), in.ramdisk.len, disk, 0) : 0;
}

#ifdef __arm64__
/* One way to start the VM. The report builds its options from this, and the started tool says which it understood. */
typedef struct {
    const char *label;
    int cpus, mem, check_us;
    bool log, own_keys, full_tree, map_disk, map_kernel, command;
    const char *words;
} variant;

static NSString *describe(const variant *v) {
    return [NSString stringWithFormat:@"%d cpu, %d MB, %s, keys %s, %s, disk %s, kernel %s, first process %s, checks every %d us, extra \"%s\"",
            v->cpus, v->mem, v->log ? "log" : "quiet", v->own_keys ? "per process" : "shared", v->full_tree ? "every device" : "needed devices",
            v->map_disk ? "mapped" : "copied", v->map_kernel ? "mapped" : "copied", v->command ? "ours" : "Apple's", v->check_us, v->words ?: ""];
}

static NSArray<NSString *> *options_of(const variant *v) {
    NSMutableArray *a = [@[@"boot", @"--cpus", @(v->cpus).stringValue, @"--memory", @(v->mem).stringValue, @"--check-us", @(v->check_us).stringValue] mutableCopy];
    if (v->log) [a addObject:@"--log"];
    if (v->own_keys) [a addObject:@"--process-keys"];
    if (v->full_tree) [a addObject:@"--full-tree"];
    if (v->map_disk) [a addObject:@"--map-disk"];
    if (v->map_kernel) [a addObject:@"--map-kernel"];
    if (v->command) [a addObject:@"--command"];
    if (v->words) [a addObjectsFromArray:@[@"--args", @(v->words)]];
    return a;
}

static int boot(int argc, char **argv) {
    vm_options o = {.quiet = true, .sample_us = 500, .seconds = 20, .after_user_ms = 300, .shared_keys = true};
    variant v = {.cpus = 4, .mem = 4096, .check_us = 500};
    bool show = false;
    static struct option opts[] = {{"log", 0, 0, 'l'}, {"cpus", 1, 0, 'c'}, {"memory", 1, 0, 'm'}, {"seconds", 1, 0, 's'},
                                   {"check-us", 1, 0, 'u'}, {"args", 1, 0, 'a'}, {"after-ms", 1, 0, 'w'}, {"process-keys", 0, 0, 'p'},
                                   {"full-tree", 0, 0, 't'}, {"map-disk", 0, 0, 'd'}, {"map-kernel", 0, 0, 'k'}, {"command", 0, 0, 'x'},
                                   {"show", 0, 0, 'h'}, {0, 0, 0, 0}};
    for (int c; (c = getopt_long(argc, argv, "", opts, NULL)) != -1;) {
        switch (c) {
        case 'l': v.log = true; break;
        case 'c': v.cpus = atoi(optarg); break;
        case 'm': v.mem = atoi(optarg); break;
        case 's': o.seconds = atoi(optarg); break;
        case 'u': v.check_us = atoi(optarg); break;
        case 'w': o.after_user_ms = atoi(optarg); break;
        case 'a': v.words = optarg; break;
        case 'p': v.own_keys = true; break;
        case 't': v.full_tree = true; break;
        case 'd': v.map_disk = true; break;
        case 'k': v.map_kernel = true; break;
        case 'x': v.command = true; break;
        case 'h': show = true; break;
        default: return usage();
        }
    }
    if (optind != argc || v.cpus < 1 || v.cpus > 16 || v.mem < 1024 || v.mem > 65536) return usage();
    printf("set %s\n", describe(&v).UTF8String);
    if (show) return 0;
    alarm((unsigned)o.seconds + 15);
    o.quiet = !v.log;
    o.shared_keys = !v.own_keys;
    o.sample_us = v.check_us;
    o.kernel_mapped = v.map_kernel;
    machine m;
    vm_defaults(&m, (uint64_t)v.mem, v.cpus);
    m.minimal_tree = !v.full_tree;
    char dir[] = "/tmp/uvm-XXXXXX";
    if (v.command) {
        if (!mkdtemp(dir)) return 1;
        o.vsock_dir = dir;
        o.command = FIRST_COMMAND;
        vm_pci(&m);
    }
    NSString *args = [NSString stringWithFormat:@"%s %s %s %s", BASE_ARGS, v.log ? "serial=3 -v wdt=-1 keepsyms=1" : "serial=0",
                      v.command ? "+own " OWN_ARGS : "", v.words ?: ""];
    uint8_t *ram;
    boot_layout l;
    make_room(&m, args.UTF8String);
    if (load(&m, args.UTF8String, 1 + arc4random_uniform(15), v.map_disk, v.map_kernel, &ram, &l)) return 1;
    printf("stage placed_in_memory %.2f\n", now_ms() - process_start_ms);
    vm_create(&m, ram);
    printf("stage vm_created %.2f\n", now_ms() - process_start_ms);
    int r = vm_boot(&m, ram, &l, &o);
    if (v.command) [NSFileManager.defaultManager removeItemAtPath:@(dir) error:nil];
    return r;
}
#endif

/* Exported kernel names, so that the emulation rig can say where the kernel waits. */
static void write_symbols(const boot_layout *l, NSString *path) {
    blob k = map_file(@"kernel.raw");
    NSMutableString *out = [NSMutableString string];
    uint64_t base = 0, off = 32;
    uint32_t n = *(uint32_t *)(k.data + 16);
    for (uint32_t i = 0; i < n; i++, off += *(uint32_t *)(k.data + off + 4)) {
        uint32_t *c = (uint32_t *)(k.data + off);
        if (c[0] == 0x19 && !strncmp((char *)&c[2], "__TEXT", 16)) base = *(uint64_t *)&c[6];
        if (c[0] != 0x80000035u) continue;
        uint64_t fo = *(uint64_t *)&c[4], eo = fo + 32;
        if (fo + 32 > k.len) continue;
        for (uint32_t j = 0, m = *(uint32_t *)(k.data + fo + 16); j < m; j++, eo += *(uint32_t *)(k.data + eo + 4)) {
            uint32_t *e = (uint32_t *)(k.data + eo);
            if (e[0] != 2) continue;
            for (uint64_t q = 0; q < e[3]; q++) {
                uint64_t at = e[2] + q * 16;
                if (at + 16 > k.len) break;
                uint32_t str = *(uint32_t *)(k.data + at);
                uint8_t type = k.data[at + 4];
                uint64_t v = *(uint64_t *)(k.data + at + 8);
                if ((type & 0xe) == 0xe && v && e[4] + (uint64_t)str < k.len)
                    [out appendFormat:@"%#llx %s\n", v - base + l->kc_va, k.data + e[4] + str];
            }
        }
    }
    [out writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

static machine plain_machine(int cpus) {
    return (machine){.ram_base = 0x40000000, .ram_size = 4ull << 30, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000,
                 .gicr_size = 0x20000ull * (unsigned)cpus, .uart = 0x09000000, .rtc = 0x09010000, .cpus = cpus, .timebase = 1000000000, .minimal_tree = 1, .soc = 0x08000000};
}

static int place(const char *dir, int cpus, const char *extra) {
    machine m = plain_machine(cpus);
    m.minimal_tree = !strstr(extra, "+full");
    if (strstr(extra, "+pci")) m.ecam = 0x10000000, m.ecam_size = 0x10000000, m.pci_mem = 0x20000000, m.pci_mem_size = 0x8000000, m.msi_frame = 0x37000000;
    uint8_t *ram;
    boot_layout l;
    NSString *args = [NSString stringWithFormat:strncmp(extra, "serial=0", 8) ? @"%s serial=3 -v wdt=-1 keepsyms=1 %s" : @"%s %s", BASE_ARGS, extra];
    bool base = make_room(&m, args.UTF8String);
    if (load(&m, args.UTF8String, 3, false, false, &ram, &l)) return 1;
    uint32_t nop = 0xd503201f;
    for (int i = 0; i < l.nsites; i++) memcpy(ram + (l.site_va[i] + 4 - l.virt_base), &nop, 4);
    uint32_t stub[8] = {0xd2a00609, 0xd5181049, 0xd5033fdf, 0x580000a0, 0x580000de, 0xaa1f03e9, 0xd61f03c0, 0xd503201f};
    uint64_t stub_data[2] = {l.bootargs_pa, l.entry_pa};
    uint8_t *at = ram + (l.load_start - m.ram_base);
    memcpy(at, stub, sizeof stub);
    memcpy(at + sizeof stub, stub_data, sizeof stub_data);
    NSString *d = @(dir);
    uint64_t len = (base ? l.ramdisk_pa : l.top_pa) - l.load_start;
    NSData *img = [NSData dataWithBytesNoCopy:ram + (l.load_start - m.ram_base) length:len freeWhenDone:NO];
    if (![img writeToFile:[d stringByAppendingPathComponent:@"ram.bin"] atomically:NO]) return 1;
    NSMutableString *j = [NSMutableString stringWithFormat:@"load %#llx\nentry %#llx\nbootargs %#llx\nkc_pa %#llx\nkc_va %#llx\ngicd %#llx\n",
                          l.load_start, l.entry_pa, l.bootargs_pa, l.kc_pa, l.kc_va, m.gicd];
    for (int i = 0; i < l.nsites; i++) [j appendFormat:@"site %#llx\n", l.site_va[i]];
    const uint32_t *w = (const uint32_t *)(ram + (l.kc_pa - m.ram_base));
    for (uint64_t i = 0; i < l.kc_size / 4; i++) {
        unsigned crn = w[i] >> 12 & 15;
        if ((w[i] & 0xffd80000) == 0xd5180000 && (crn == 11 || crn == 15) && boot_symbol(&l, l.kc_va + i * 4))
            [j appendFormat:@"impdef %#llx %#x\n", l.kc_va + i * 4, w[i]];
    }
    if (strstr(extra, "+base-disk")) [j appendFormat:@"disk %@\n", in_cache(@"base.img")];
    if (base) [j appendFormat:@"memdisk %#llx %#x %@\n", l.ramdisk_pa, VOLUME_AT, in_cache(@"base.img")];
    if (strstr(extra, "+net")) [j appendString:@"net 1\n"];
    [j appendFormat:@"ram_size %#llx\n", m.ram_size];
    [j appendFormat:@"cpus %#x\naes %#llx\naes_irq %#x\necam %#llx\necam_size %#llx\npci_mem %#llx\npci_mem_size %#llx\nmsi_frame %#llx\n", cpus, l.aes_pa[0], l.aes_irq,
     m.ecam, m.ecam_size, m.pci_mem, m.pci_mem_size, m.msi_frame];
    int found[2] = {0, 0};
    for (uint64_t i = 0; i < l.kc_size / 4 && !(found[0] && found[1]); i++) {
        if (!strstr(boot_symbol(&l, l.kc_va + i * 4) ?: "", "kernel")) continue;
        if (!found[0] && (w[i] & ~31u) == 0xd5184020) found[0] = 1, [j appendFormat:@"set_elr %#llx\nset_elr_reg %#x\n", l.kc_va + i * 4, w[i] & 31];
        if (!found[1] && w[i] == 0xd69f03e0) found[1] = 1, [j appendFormat:@"eret %#llx\n", l.kc_va + i * 4];
    }
    printf("nonce slot wait %u ms at %#llx\n", l.sleep_ms, l.sleep_va);
    printf("aes %#llx %#llx interrupt %#x, helper instructions %d %d\n", l.aes_pa[0], l.aes_pa[1], l.aes_irq, found[0], found[1]);
    for (int i = 0; i < l.nkexts; i++) [j appendFormat:@"kext %#llx %#llx %s\n", l.kexts[i].lo, l.kexts[i].hi, l.kexts[i].name];
    [j writeToFile:[d stringByAppendingPathComponent:@"layout.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    write_symbols(&l, [d stringByAppendingPathComponent:@"symbols.txt"]);
    printf("kernel uuid %s, %d entries, %d pointer-authentication call sites, %llu MB placed\n", l.kernel_uuid, l.nkexts, l.nsites,
           len >> 20);
    return 0;
}

#ifdef __arm64__
static pid_t child;

static void end_with_child(int sig) {
    if (child > 0) kill(child, SIGKILL);
    _exit(128 + sig);
}

static NSString *sysctl_text(const char *name) {
    char b[256] = "";
    size_t n = sizeof b;
    sysctlbyname(name, b, &n, NULL, 0);
    return @(b);
}

static NSString *self_path(void) {
    char path[4096];
    uint32_t n = sizeof path;
    _NSGetExecutablePath(path, &n);
    return @(path);
}

static NSString *power(void) {
    NSTask *t = [NSTask new];
    NSPipe *p = [NSPipe pipe];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pmset"];
    t.arguments = @[@"-g"];
    t.standardOutput = p;
    if (![t launchAndReturnError:nil]) return @"unknown";
    NSString *all = [[NSString alloc] initWithData:[p.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSString *l in [all componentsSeparatedByString:@"\n"])
        if ([l containsString:@"powermode"] || [l containsString:@"lowpowermode"] || [l containsString:@"Now drawing"])
            [kept addObject:[l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
    return [kept componentsJoinedByString:@", "];
}

static NSString *run_self(NSArray<NSString *> *args, int limit, bool show) {
    int ended = 0, *status = &ended;
    char path[4096];
    uint32_t n = sizeof path;
    _NSGetExecutablePath(path, &n);
    int fd[2];
    pipe(fd);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fd[1], 1);
    posix_spawn_file_actions_adddup2(&fa, fd[1], 2);
    posix_spawn_file_actions_addclose(&fa, fd[0]);
    char *argv[32] = {path};
    for (NSUInteger i = 0; i < args.count && i < 30; i++) argv[i + 1] = strdup(args[i].UTF8String);
    extern char **environ;
    pid_t pid;
    if (posix_spawn(&pid, path, &fa, NULL, argv, environ)) return @"couldn't start\n";
    child = pid;
    close(fd[1]);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0));
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, limit * NSEC_PER_SEC), DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(t, ^{ kill(pid, SIGKILL); });
    dispatch_resume(t);
    NSMutableData *all = [NSMutableData data];
    char buf[4096];
    for (ssize_t r; (r = read(fd[0], buf, sizeof buf)) > 0;) {
        [all appendBytes:buf length:(NSUInteger)r];
        if (show) fwrite(buf, 1, (size_t)r, stdout), fflush(stdout);
    }
    close(fd[0]);
    waitpid(pid, status, 0);
    child = 0;
    dispatch_source_cancel(t);
    NSString *s = [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:all encoding:NSISOLatin1StringEncoding];
    if (WIFSIGNALED(*status)) {
        NSString *how = [NSString stringWithFormat:@"ended by signal %d\n", WTERMSIG(*status)];
        if (show) printf("%s", how.UTF8String);
        s = [s stringByAppendingString:how];
    }
    return s;
}

static double stage(NSString *out, NSString *name) {
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        NSString *p = [NSString stringWithFormat:@"stage %@ ", name];
        if ([l hasPrefix:p]) return [l substringFromIndex:p.length].doubleValue;
    }
    return -1;
}

static NSString *trouble(NSString *out) {
    NSMutableString *t = [NSMutableString string];
    for (NSString *l in [out componentsSeparatedByString:@"\n"])
        if ([l hasPrefix:@"stopped after"] || [l hasPrefix:@"error:"] || [l hasPrefix:@"note"] || [l hasPrefix:@"ended by"] || [l hasPrefix:@"guest's panic"])
            [t appendFormat:@"    %@\n", l];
    return t;
}

static const variant logs[] = {
    {"with its log, Apple's first process", 1, 4096, 500, .log = true},
    {"with its log, our first process and command", 1, 4096, 500, .log = true, .command = true},
    {"with its log, a set of keys for each process", 1, 4096, 500, .log = true, .own_keys = true},
    {"with its log and every device of Apple's tree", 1, 4096, 500, .log = true, .full_tree = true},
};

static const variant quiet[] = {
    {"as in 0.0.5", 4, 4096, 500, .words = "+sleep"},
    {"settings without waits", 4, 4096, 500},
    {"disk mapped", 4, 4096, 500, .map_disk = true},
    {"disk and kernel mapped", 4, 4096, 500, .map_disk = true, .map_kernel = true},
    {"our first process", 4, 4096, 500, .map_disk = true, .map_kernel = true, .command = true},
    {"the same, never interrupted", 4, 4096, 0, .map_disk = true, .map_kernel = true, .command = true},
    {"keys for each process", 4, 4096, 0, .map_disk = true, .map_kernel = true, .command = true, .own_keys = true},
    {"1 processor", 1, 4096, 0, .map_disk = true, .map_kernel = true, .command = true},
    {"2 processors", 2, 4096, 0, .map_disk = true, .map_kernel = true, .command = true},
    {"2 GB", 4, 2048, 0, .map_disk = true, .map_kernel = true, .command = true},
};
#define COUNT(a) ((int)(sizeof(a) / sizeof *(a)))

static NSString *run_variant(const variant *v, NSArray<NSString *> *more, int limit, bool show) {
    NSString *out = run_self([options_of(v) arrayByAddingObjectsFromArray:more], limit, show);
    NSString *want = [NSString stringWithFormat:@"set %@\n", describe(v)];
    if ([out rangeOfString:want].location != NSNotFound) return out;
    NSString *bad = [NSString stringWithFormat:@"error: \"%s\" was started with other settings\n", v->label];
    if (show) printf("%s", bad.UTF8String);
    return [out stringByAppendingString:bad];
}

/* Asks the tool what it would do for each line of the report. */
static int plan(void) {
    int bad = 0;
    for (int i = 0; i < COUNT(logs) + COUNT(quiet); i++) {
        const variant *v = i < COUNT(logs) ? &logs[i] : &quiet[i - COUNT(logs)];
        NSString *out = run_variant(v, @[@"--show"], 10, false);
        printf("%-44s %s", v->label, out.UTF8String);
        bad += [out containsString:@"error:"];
    }
    return bad != 0;
}

static int report(void) {
    signal(SIGTERM, end_with_child);
    signal(SIGINT, end_with_child);
    printf("uvm-boot-test %s\n", VERSION);
    printf("host %s, macOS %s (%s), %.0f GB\n", sysctl_text("machdep.cpu.brand_string").UTF8String,
           sysctl_text("kern.osproductversion").UTF8String, sysctl_text("kern.osversion").UTF8String,
           (double)NSProcessInfo.processInfo.physicalMemory / (1 << 30));
    printf("power %s\n", power().UTF8String);
    printf("\n== 1. What the hypervisor allows\n");
    run_self(@[@"probe"], 30, true);
    printf("\n== 2. Parts from Apple's restore image\n");
    if (fetch_all(nil)) {
        printf("stopped: the parts couldn't be downloaded\n");
        return 1;
    }
    NSString *ours = [[self_path() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"uvm-init"];
    if (prepare_kernel() || prepare(ours)) {
        printf("stopped: the disk with our first process couldn't be made\nend of report\n");
        return 1;
    }
    double limit = now_ms() + 10 * 60 * 1000;
    for (int i = 0; i < COUNT(logs); i++) {
        printf("\n== 3%c. A start %s\n", 'a' + i, logs[i].label);
        run_variant(&logs[i], @[@"--seconds", @"60", @"--after-ms", @"1000"], 85, true);
    }
    printf("\n== 4. Quiet starts. All times in ms from the start of our tool\n");
    printf("%-29s %9s %9s %9s %9s %9s\n", "", "placed", "kernel", "program", "agent", "command");
    NSMutableString *last = [NSMutableString string];
    for (int i = 0; i < COUNT(quiet) && now_ms() < limit; i++) {
        for (int k = 0; k < 5 && now_ms() < limit; k++) {
            NSString *out = run_variant(&quiet[i], @[], 40, false);
            printf("%-26s #%d", quiet[i].label, k + 1);
            for (NSString *s in @[@"placed_in_memory", @"kernel_entered", @"first_program", @"agent_ready", @"first_command"]) {
                double t = stage(out, s);
                if (t < 0) printf(" %9s", "-"); else printf(" %9.1f", t);
            }
            printf("\n%s", [out containsString:@"error:"] ? trouble(out).UTF8String : "");
            if (k == 4) [last setString:out];
            if (stage(out, quiet[i].command ? @"first_command" : @"first_program") >= 0) continue;
            printf("%s", out.UTF8String);
            break;
        }
        if (i == 3 || i == 4) printf("-- detail of the last one\n%s--\n", last.UTF8String);
    }
    if (now_ms() >= limit) printf("stopped: the time for this report is up\n");
    printf("\nend of report\n");
    return 0;
}
#endif

#ifdef __arm64__
/* So that loading the program itself is part of every time. */
static double since_start_ms(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    struct kinfo_proc p;
    struct timeval now;
    size_t n = sizeof p;
    if (sysctl(mib, 4, &p, &n, NULL, 0) || gettimeofday(&now, NULL)) return 0;
    return (double)(now.tv_sec - p.kp_proc.p_starttime.tv_sec) * 1000 + (now.tv_usec - p.kp_proc.p_starttime.tv_usec) / 1000.0;
}
#endif

int main(int argc, char **argv) {
#ifdef __arm64__
    process_start_ms = now_ms() - since_start_ms();
#endif
    setvbuf(stdout, NULL, _IOLBF, 0);
    @autoreleasepool {
        if (argc < 2) return usage();
        NSString *cmd = @(argv[1]);
#ifdef __arm64__
        if ([cmd isEqual:@"report"]) return report();
        if ([cmd isEqual:@"plan"]) return plan();
        if ([cmd isEqual:@"probe"]) { alarm(20); return probe_run(); }
        if ([cmd isEqual:@"boot"]) return boot(argc - 1, argv + 1);
#endif
        if ([cmd isEqual:@"fetch"]) return fetch_all(argc > 2 ? @(argv[2]) : nil) ? 1 : 0;
        if ([cmd isEqual:@"prepare-base"] && argc > 2) return base_prepare(@(argv[2])) ? 1 : 0;
        if ([cmd isEqual:@"fetch-base"]) return fetch_base() ? 1 : 0;
        if ([cmd isEqual:@"fetch-part"] && argc > 3) return fetch_part(@(argv[2]), @(argv[3])) ? 1 : 0;
        if ([cmd isEqual:@"list"]) return fetch_list() ? 1 : 0;
        if ([cmd isEqual:@"place"] && argc > 3) return place(argv[2], atoi(argv[3]), argc > 4 ? argv[4] : "");
        if ([cmd isEqual:@"prepare"] && argc > 2) return prepare(@(argv[2]));
        if ([cmd isEqual:@"tree"]) {
            blob b = map_file(@"devicetree.raw");
            dt_node *n = b.data ? dt_parse(b.data, b.len) : NULL;
            if (!n) return 1;
            dt_node *one = argc > 2 ? dt_path(n, argv[2]) : NULL;
            if (!one) return dt_dump_shape(n, 0), 0;
            for (uint32_t i = 0; i < one->nprops; i++) {
                printf("%s", one->props[i].name);
                for (uint32_t k = 0; k + 4 <= one->props[i].len; k += 4) printf(" %#x", *(uint32_t *)(one->props[i].data + k));
                printf("\n");
            }
            return 0;
        }
        if ([cmd isEqual:@"clean"]) return [NSFileManager.defaultManager removeItemAtPath:cache_dir() error:nil] ? 0 : 1;
        return usage();
    }
}

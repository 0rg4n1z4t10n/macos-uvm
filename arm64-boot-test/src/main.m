#import "fetch.h"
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
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef VERSION
#define VERSION "dev"
#endif

static const char *BASE_ARGS = "rd=md0 -restore -noprogress -nobsdmgroot";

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
                    "       uvm-boot-test boot [--log] [--cpus N] [--memory MB] [--seconds N] [--sample-us N]\n"
                    "                          [--args \"BOOT ARGS\"] [--shared-keys] [--minimal-tree] [--map-disk]\n"
                    "       uvm-boot-test place DIR CPUS [BOOT ARGS]   write the loaded memory for QEMU's virt machine\n");
    return 64;
}

static NSString *in_cache(NSString *name) { return [cache_dir() stringByAppendingPathComponent:name]; }

static int run_tool(NSArray<NSString *> *args) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:args[0]];
    t.arguments = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
    t.standardOutput = NSFileHandle.fileHandleWithStandardError;
    NSError *e = nil;
    if (![t launchAndReturnError:&e]) return -1;
    [t waitUntilExit];
    return t.terminationStatus;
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
    if (run_tool(@[@"/usr/bin/hdiutil", @"attach", @"-quiet", @"-nobrowse", @"-noverify", @"-imagekey", @"diskimage-class=CRawDiskImage", @"-mountpoint", at, disk]))
        return fprintf(stderr, "error: the disk can't be opened\n"), 1;
    NSString *first = [at stringByAppendingPathComponent:@"sbin/launchd"], *kept = [first stringByAppendingString:@".apple"];
    int bad = rename(first.fileSystemRepresentation, kept.fileSystemRepresentation) ||
              copyfile(program.fileSystemRepresentation, first.fileSystemRepresentation, NULL, COPYFILE_DATA) ||
              chmod(first.fileSystemRepresentation, 0755);
    if (bad) fprintf(stderr, "error: the disk can't be changed: %s\n", strerror(errno));
    if (run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", at]) && run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", @"-force", at]))
        return fprintf(stderr, "error: the disk can't be closed\n"), 1;
    if (!bad) {
        printf("first process");
        for (int i = 0; i < 20; i++) printf("%s%02x", i ? "" : " ", hash[i]);
        printf(", %u trusted programs\n", *(uint32_t *)(map_file(@"own-trustcache.raw").data + 20));
    }
    return bad;
}

/* Words that start with + are for the loader: +own starts the prepared disk, +node/property=number sets a value in the device tree. */
static NSString *take_words(NSString *args, NSMutableString *tree, bool *own) {
    NSMutableArray *rest = [NSMutableArray array];
    for (NSString *w in [args componentsSeparatedByString:@" "]) {
        if ([w isEqual:@"+own"]) *own = true;
        else if ([w hasPrefix:@"+"]) [tree appendFormat:@" %@", [w substringFromIndex:1]];
        else [rest addObject:w];
    }
    return [rest componentsJoinedByString:@" "];
}

static int load(const machine *m, const char *all_args, unsigned slide, bool map_disk, uint8_t **ram, boot_layout *l) {
    NSMutableString *tree = [NSMutableString string];
    bool own = false;
    const char *args = take_words(@(all_args), tree, &own).UTF8String;
    NSString *disk = own ? @"own-ramdisk.raw" : @"ramdisk.raw";
    boot_inputs in = {.kernel = map_file(@"kernel.raw"), .devicetree = map_file(@"devicetree.raw"),
                      .trustcache = map_file(own ? @"own-trustcache.raw" : @"trustcache.raw"), .ramdisk = map_file(disk),
                      .bootargs = args, .sip_flags = 0xfff, .slide_blocks = slide, .ramdisk_elsewhere = map_disk,
                      .tree_values = tree.UTF8String};
    if (!in.kernel.data || !in.devicetree.data || !in.trustcache.data || !in.ramdisk.data) {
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
    if (map_disk) {
        int fd = open(in_cache(disk).fileSystemRepresentation, O_RDONLY);
        void *at = mmap(*ram + (l->ramdisk_pa - m->ram_base), in.ramdisk.len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0);
        close(fd);
        if (at == MAP_FAILED) {
            fprintf(stderr, "error: the disk image can't be mapped: %s\n", strerror(errno));
            return -1;
        }
    }
    return 0;
}

#ifdef __arm64__
static int boot(int argc, char **argv) {
    vm_options o = {.quiet = true, .sample_us = 500, .seconds = 20, .after_user_ms = 300};
    int cpus = 4, mem = 4096, minimal = 0, map_disk = 0;
    const char *extra = "";
    static struct option opts[] = {{"log", 0, 0, 'l'}, {"cpus", 1, 0, 'c'}, {"memory", 1, 0, 'm'}, {"seconds", 1, 0, 's'},
                                   {"sample-us", 1, 0, 'u'}, {"args", 1, 0, 'a'}, {"after-ms", 1, 0, 'w'},
                                   {"shared-keys", 0, 0, 'p'}, {"minimal-tree", 0, 0, 't'}, {"map-disk", 0, 0, 'd'}, {0, 0, 0, 0}};
    for (int c; (c = getopt_long(argc, argv, "", opts, NULL)) != -1;) {
        switch (c) {
        case 'l': o.quiet = false; break;
        case 'c': cpus = atoi(optarg); break;
        case 'm': mem = atoi(optarg); break;
        case 's': o.seconds = atoi(optarg); break;
        case 'u': o.sample_us = atoi(optarg); break;
        case 'w': o.after_user_ms = atoi(optarg); break;
        case 'a': extra = optarg; break;
        case 'p': o.shared_keys = true; break;
        case 't': minimal = 1; break;
        case 'd': map_disk = 1; break;
        default: return usage();
        }
    }
    if (cpus < 1 || cpus > 16 || mem < 1024 || mem > 65536) return usage();
    machine m;
    alarm((unsigned)o.seconds + 15);
    vm_defaults(&m, (uint64_t)mem, cpus);
    m.minimal_tree = minimal;
    NSString *args = [NSString stringWithFormat:@"%s %s %s", BASE_ARGS, o.quiet ? "serial=0" : "serial=3 -v wdt=-1 keepsyms=1", extra];
    uint8_t *ram;
    boot_layout l;
    if (load(&m, args.UTF8String, 1 + arc4random_uniform(15), map_disk, &ram, &l)) return 1;
    printf("stage placed_in_memory %.2f\n", now_ms() - process_start_ms);
    double t = now_ms();
    vm_create(&m, ram);
    printf("stage vm_created_in %.2f\n", now_ms() - t);
    return vm_boot(&m, ram, &l, &o);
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

static int place(const char *dir, int cpus, const char *extra) {
    machine m = {.ram_base = 0x40000000, .ram_size = 4ull << 30, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000,
                 .gicr_size = 0x20000ull * (unsigned)cpus, .uart = 0x09000000, .rtc = 0x09010000, .cpus = cpus, .timebase = 1000000000, .minimal_tree = !strstr(extra, "+full"), .soc = 0x08000000};
    uint8_t *ram;
    boot_layout l;
    NSString *args = [NSString stringWithFormat:strncmp(extra, "serial=0", 8) ? @"%s serial=3 -v wdt=-1 keepsyms=1 %s" : @"%s %s", BASE_ARGS, extra];
    if (load(&m, args.UTF8String, 3, false, &ram, &l)) return 1;
    uint32_t nop = 0xd503201f;
    for (int i = 0; i < l.nsites; i++) memcpy(ram + (l.site_va[i] + 4 - l.virt_base), &nop, 4);
    uint32_t stub[8] = {0xd2a00609, 0xd5181049, 0xd5033fdf, 0x580000a0, 0x580000de, 0xaa1f03e9, 0xd61f03c0, 0xd503201f};
    uint64_t stub_data[2] = {l.bootargs_pa, l.entry_pa};
    uint8_t *at = ram + (l.load_start - m.ram_base);
    memcpy(at, stub, sizeof stub);
    memcpy(at + sizeof stub, stub_data, sizeof stub_data);
    NSString *d = @(dir);
    uint64_t len = l.top_pa - l.load_start;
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
    [j appendFormat:@"cpus %#x\naes %#llx\naes_irq %#x\n", cpus, l.aes_pa[0], l.aes_irq];
    int found[2] = {0, 0};
    for (uint64_t i = 0; i < l.kc_size / 4 && !(found[0] && found[1]); i++) {
        if (!strstr(boot_symbol(&l, l.kc_va + i * 4) ?: "", "kernel")) continue;
        if (!found[0] && (w[i] & ~31u) == 0xd5184020) found[0] = 1, [j appendFormat:@"set_elr %#llx\nset_elr_reg %#x\n", l.kc_va + i * 4, w[i] & 31];
        if (!found[1] && w[i] == 0xd69f03e0) found[1] = 1, [j appendFormat:@"eret %#llx\n", l.kc_va + i * 4];
    }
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
    char *argv[16] = {path};
    for (NSUInteger i = 0; i < args.count && i < 14; i++) argv[i + 1] = strdup(args[i].UTF8String);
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
        if ([l hasPrefix:@"stopped after"] || [l hasPrefix:@"error:"] || [l hasPrefix:@"note"] || [l hasPrefix:@"ended by"])
            [t appendFormat:@"    %@\n", l];
    return t;
}

static int report(void) {
    signal(SIGTERM, end_with_child);
    signal(SIGINT, end_with_child);
    printf("uvm-boot-test %s\n", VERSION);
    printf("host %s, macOS %s (%s), %.0f GB\n", sysctl_text("machdep.cpu.brand_string").UTF8String,
           sysctl_text("kern.osproductversion").UTF8String, sysctl_text("kern.osversion").UTF8String,
           (double)NSProcessInfo.processInfo.physicalMemory / (1 << 30));
    printf("\n== 1. What the hypervisor allows\n");
    run_self(@[@"probe"], 30, true);
    printf("\n== 2. Parts from Apple's restore image\n");
    if (fetch_all(nil)) {
        printf("stopped: the parts couldn't be downloaded\n");
        return 1;
    }
    double limit = now_ms() + 10 * 60 * 1000;
    static const struct { const char *title, *options[2]; } tries[] = {
        {"only the devices it needs", {"--minimal-tree", NULL}},
        {"every device listed", {NULL, NULL}},
        {"only the devices it needs, one set of keys for everything", {"--minimal-tree", "--shared-keys"}},
    };
    int works = -1;
    for (int i = 0; i < 3; i++) {
        if (i == 2 && works >= 0) break;
        printf("\n== 3%c. Kernel boot with its log, %s\n", 'a' + i, tries[i].title);
        NSMutableArray *a = [@[@"boot", @"--log", @"--cpus", @"1", @"--seconds", @"75", @"--after-ms", @"5000"] mutableCopy];
        for (int k = 0; k < 2; k++) if (tries[i].options[k]) [a addObject:@(tries[i].options[k])];
        NSString *log = run_self(a, 100, works < 0);
        double first = stage(log, @"first_program");
        if (works >= 0 && first >= 0) printf("Reached the first program too, after %.1f ms.\n%s", first, trouble(log).UTF8String);
        else if (works >= 0) printf("%s", log.UTF8String);
        if (works < 0 && first >= 0) works = i;
    }
    if (works < 0) {
        printf("\nThe kernel didn't reach its first program, so there are no timings to take.\nend of report\n");
        return 1;
    }
    printf("\n== 4. Quiet boots, times in ms, %s\n", tries[works].title);
    printf("%-29s %9s %10s %14s\n", "cpus and memory", "placed", "entered", "first program");
    static const struct { int cpus, mem; const char *options[2], *label; } sets[] = {
        {1, 2048, {"", ""}, ""}, {4, 2048, {"", ""}, ""}, {4, 4096, {"", ""}, ""}, {4, 4096, {"--shared-keys", ""}, "shared keys"},
        {4, 4096, {"--map-disk", ""}, "mapped disk"}, {4, 4096, {"--sample-us", "2000"}, "fewer checks"}, {4, 8192, {"", ""}, ""}};
    NSString *last = @"";
    for (size_t i = 0; i < sizeof sets / sizeof *sets; i++) {
        for (int k = 0; k < 3; k++) {
            if (now_ms() > limit) {
                printf("stopped: the time for this report is up\n");
                i = sizeof sets / sizeof *sets;
                break;
            }
            NSMutableArray *a = [@[@"boot", @"--cpus", @(sets[i].cpus).stringValue, @"--memory", @(sets[i].mem).stringValue] mutableCopy];
            for (int o = 0; o < 2; o++) {
                if (*sets[i].options[o]) [a addObject:@(sets[i].options[o])];
                if (tries[works].options[o]) [a addObject:@(tries[works].options[o])];
            }
            NSString *out = run_self(a, 40, false);
            double first = stage(out, @"first_program");
            printf("%d cpu, %d MB %-12s #%d %9.1f %10.1f %14.1f\n", sets[i].cpus, sets[i].mem, sets[i].label, k + 1,
                   stage(out, @"placed_in_memory"), stage(out, @"enter_kernel_after_start"), first);
            if (first < 0) {
                printf("%s", out.UTF8String);
                break;
            }
            if (!*sets[i].label) last = out;
        }
    }
    printf("\n== 5. Detail of the last quiet boot\n%s", last.UTF8String);
    printf("\nend of report\n");
    return 0;
}
#endif

int main(int argc, char **argv) {
#ifdef __arm64__
    process_start_ms = now_ms();
#endif
    setvbuf(stdout, NULL, _IOLBF, 0);
    @autoreleasepool {
        if (argc < 2) return usage();
        NSString *cmd = @(argv[1]);
#ifdef __arm64__
        if ([cmd isEqual:@"report"]) return report();
        if ([cmd isEqual:@"probe"]) { alarm(20); return probe_run(); }
        if ([cmd isEqual:@"boot"]) return boot(argc - 1, argv + 1);
#endif
        if ([cmd isEqual:@"fetch"]) return fetch_all(argc > 2 ? @(argv[2]) : nil) ? 1 : 0;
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

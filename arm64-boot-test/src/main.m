#import "fetch.h"
#include "dt.h"
#include "hv.h"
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

static const char *BASE_ARGS = "rd=md0 wdt=-1 keepsyms=1";

static int usage(void) {
    fprintf(stderr, "usage: uvm-boot-test report | probe | fetch [URL] | tree | clean\n"
                    "       uvm-boot-test boot [--log] [--cpus N] [--memory MB] [--seconds N] [--sample-us N]\n"
                    "                          [--args \"BOOT ARGS\"] [--change-kernel-in-memory]\n"
                    "       uvm-boot-test place DIR   write the loaded memory for QEMU's virt machine\n");
    return 64;
}

static int load(const machine *m, const char *args, unsigned slide, uint8_t **ram, boot_layout *l) {
    boot_inputs in = {.kernel = map_file(@"kernel.raw"), .devicetree = map_file(@"devicetree.raw"),
                      .trustcache = map_file(@"trustcache.raw"), .ramdisk = map_file(@"ramdisk.raw"),
                      .bootargs = args, .sip_flags = 0xfff, .slide_blocks = slide};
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
    return 0;
}

static int boot(int argc, char **argv) {
    vm_options o = {.quiet = true, .sample_us = 500, .seconds = 20, .after_user_ms = 300};
    int cpus = 4, mem = 4096;
    const char *extra = "";
    static struct option opts[] = {{"log", 0, 0, 'l'}, {"cpus", 1, 0, 'c'}, {"memory", 1, 0, 'm'}, {"seconds", 1, 0, 's'},
                                   {"sample-us", 1, 0, 'u'}, {"args", 1, 0, 'a'}, {"after-ms", 1, 0, 'w'},
                                   {"change-kernel-in-memory", 0, 0, 'p'}, {0, 0, 0, 0}};
    for (int c; (c = getopt_long(argc, argv, "", opts, NULL)) != -1;) {
        switch (c) {
        case 'l': o.quiet = false; break;
        case 'c': cpus = atoi(optarg); break;
        case 'm': mem = atoi(optarg); break;
        case 's': o.seconds = atoi(optarg); break;
        case 'u': o.sample_us = atoi(optarg); break;
        case 'w': o.after_user_ms = atoi(optarg); break;
        case 'a': extra = optarg; break;
        case 'p': o.patch_kernel = true; break;
        default: return usage();
        }
    }
    if (cpus < 1 || cpus > 16 || mem < 1024 || mem > 65536) return usage();
    machine m;
    vm_defaults(&m, (uint64_t)mem, cpus);
    NSString *args = [NSString stringWithFormat:@"%s %s %s", BASE_ARGS, o.quiet ? "serial=0" : "serial=3 -v debug=0x14e", extra];
    uint8_t *ram;
    boot_layout l;
    if (load(&m, args.UTF8String, 1 + arc4random_uniform(15), &ram, &l)) return 1;
    printf("stage placed_in_memory %.2f\n", now_ms() - process_start_ms);
    double t = now_ms();
    vm_create(&m, ram);
    printf("stage vm_created_in %.2f\n", now_ms() - t);
    return vm_boot(&m, ram, &l, &o);
}

static int place(const char *dir) {
    machine m = {.ram_base = 0x40000000, .ram_size = 4ull << 30, .gicd = 0x08000000, .gicd_size = 0x10000, .gicr = 0x080a0000,
                 .gicr_size = 0x20000, .uart = 0x09000000, .rtc = 0x09010000, .cpus = 1, .timebase = 1000000000, .qemu_virt = 1};
    uint8_t *ram;
    boot_layout l;
    NSString *args = [NSString stringWithFormat:@"%s serial=3 -v debug=0x14e", BASE_ARGS];
    if (load(&m, args.UTF8String, 3, &ram, &l)) return 1;
    uint32_t stub[8] = {0xd2a00609, 0xd5181049, 0xd5033fdf, 0x580000a0, 0x580000de, 0xaa1f03e9, 0xd61f03c0, 0xd503201f};
    uint64_t stub_data[2] = {l.bootargs_pa, l.entry_pa};
    uint8_t *at = ram + (l.load_start - m.ram_base);
    memcpy(at, stub, sizeof stub);
    memcpy(at + sizeof stub, stub_data, sizeof stub_data);
    NSString *d = @(dir);
    uint64_t len = l.top_pa - l.load_start;
    NSData *img = [NSData dataWithBytesNoCopy:ram + (l.load_start - m.ram_base) length:len freeWhenDone:NO];
    if (![img writeToFile:[d stringByAppendingPathComponent:@"ram.bin"] atomically:NO]) return 1;
    NSMutableString *j = [NSMutableString stringWithFormat:@"load %#llx\nentry %#llx\nbootargs %#llx\nkc_pa %#llx\nkc_va %#llx\n",
                          l.load_start, l.entry_pa, l.bootargs_pa, l.kc_pa, l.kc_va];
    for (int i = 0; i < l.nsites; i++) [j appendFormat:@"site %#llx\n", l.site_va[i]];
    const uint32_t *w = (const uint32_t *)(ram + (l.kc_pa - m.ram_base));
    for (uint64_t i = 0; i < l.kc_size / 4; i++) {
        unsigned crn = w[i] >> 12 & 15;
        if ((w[i] & 0xffd80000) == 0xd5180000 && (crn == 11 || crn == 15) && boot_symbol(&l, l.kc_va + i * 4))
            [j appendFormat:@"impdef %#llx %#x\n", l.kc_va + i * 4, w[i]];
    }
    for (int i = 0; i < l.nkexts; i++) [j appendFormat:@"kext %#llx %#llx %s\n", l.kexts[i].lo, l.kexts[i].hi, l.kexts[i].name];
    [j writeToFile:[d stringByAppendingPathComponent:@"layout.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    printf("kernel uuid %s, %d entries, %d pointer-authentication call sites, %llu MB placed\n", l.kernel_uuid, l.nkexts, l.nsites,
           len >> 20);
    return 0;
}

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

static NSString *run_self(NSArray<NSString *> *args, int limit, int *status) {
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
    for (ssize_t r; (r = read(fd[0], buf, sizeof buf)) > 0;) [all appendBytes:buf length:(NSUInteger)r];
    close(fd[0]);
    waitpid(pid, status, 0);
    child = 0;
    dispatch_source_cancel(t);
    NSString *s = [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:all encoding:NSISOLatin1StringEncoding];
    if (WIFSIGNALED(*status)) s = [s stringByAppendingFormat:@"ended by signal %d\n", WTERMSIG(*status)];
    return s;
}

static double stage(NSString *out, NSString *name) {
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        NSString *p = [NSString stringWithFormat:@"stage %@ ", name];
        if ([l hasPrefix:p]) return [l substringFromIndex:p.length].doubleValue;
    }
    return -1;
}

static int report(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    signal(SIGTERM, end_with_child);
    signal(SIGINT, end_with_child);
    printf("uvm-boot-test %s\n", VERSION);
    printf("host %s, macOS %s (%s), %.0f GB, hypervisor %s\n", sysctl_text("machdep.cpu.brand_string").UTF8String,
           sysctl_text("kern.osproductversion").UTF8String, sysctl_text("kern.osversion").UTF8String,
           (double)NSProcessInfo.processInfo.physicalMemory / (1 << 30), hv_vcpu_get_exec_time ? "available" : "missing");
    int st = 0;
    printf("\n== 1. What the hypervisor allows\n%s", run_self(@[@"probe"], 30, &st).UTF8String);
    printf("\n== 2. Parts from Apple's restore image\n");
    if (fetch_all(nil)) {
        printf("stopped: the parts couldn't be downloaded\n");
        return 1;
    }
    printf("\n== 3. Kernel boot with its log\n");
    NSString *log = run_self(@[@"boot", @"--log", @"--cpus", @"1", @"--seconds", @"40", @"--after-ms", @"8000"], 60, &st);
    printf("%s", log.UTF8String);
    printf("\n== 4. Quiet boots, times in ms\n");
    printf("%-22s %10s %10s %14s\n", "cpus and memory", "placed", "entered", "first program");
    struct { int cpus, mem; } sets[] = {{1, 2048}, {1, 4096}, {4, 2048}, {4, 4096}, {4, 8192}};
    NSString *last = @"";
    for (size_t i = 0; i < sizeof sets / sizeof *sets; i++) {
        for (int k = 0; k < 3; k++) {
            NSString *out = run_self(@[@"boot", @"--cpus", @(sets[i].cpus).stringValue, @"--memory", @(sets[i].mem).stringValue], 40, &st);
            printf("%d cpu, %d MB #%d%*s %10.1f %10.1f %14.1f\n", sets[i].cpus, sets[i].mem, k + 1, sets[i].mem > 9999 ? 3 : 4, "",
                   stage(out, @"placed_in_memory"), stage(out, @"enter_kernel_after_start"), stage(out, @"first_program"));
            last = out;
        }
    }
    printf("\n== 5. Detail of the last quiet boot\n%s", last.UTF8String);
    printf("\nend of report\n");
    return 0;
}

int main(int argc, char **argv) {
    process_start_ms = now_ms();
    @autoreleasepool {
        if (argc < 2) return usage();
        NSString *cmd = @(argv[1]);
        if ([cmd isEqual:@"report"]) return report();
        if ([cmd isEqual:@"probe"]) return probe_run();
        if ([cmd isEqual:@"fetch"]) return fetch_all(argc > 2 ? @(argv[2]) : nil) ? 1 : 0;
        if ([cmd isEqual:@"boot"]) return boot(argc - 1, argv + 1);
        if ([cmd isEqual:@"place"] && argc > 2) return place(argv[2]);
        if ([cmd isEqual:@"tree"]) {
            blob b = map_file(@"devicetree.raw");
            dt_node *n = b.data ? dt_parse(b.data, b.len) : NULL;
            if (!n) return 1;
            dt_dump_shape(n, 0);
            return 0;
        }
        if ([cmd isEqual:@"clean"]) return [NSFileManager.defaultManager removeItemAtPath:cache_dir() error:nil] ? 0 : 1;
        return usage();
    }
}

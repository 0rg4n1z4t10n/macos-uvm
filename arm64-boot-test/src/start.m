#import "base.h"
#import "image.h"
#import "start.h"
#include "../gfx/gfx.h"
#include "ask.h"
#include "devices.h"
#include "hv.h"
#include "../old/place.h"
#include "stamp.h"
#include "../window/host.h"
#import <AppKit/AppKit.h>
#include <pthread.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define KERNEL_NEEDS "-restore -noprogress -nobsdmgroot"

static int events = -1;
static char vsock[PATH_MAX];

static int usage(void) {
    fprintf(stderr,
            "usage: uvm-start IMAGE VMDIR       start the VM and stay until it ends, or in the background without EVENTS_FD and FOREGROUND\n"
            "       uvm-start --stop VMDIR      power it off\n"
            "       uvm-start --make-base DIR   DIR/base.img and what belongs to it, from Apple's restore image. ROOM=MB leaves free space on it for VMs with WRITES, which takes none on this Mac\n"
            "IMAGE is base.img of such a folder. VMDIR keeps system-id, serial.log, vmm.err, uvm-vmm.pid and vsock/.\n"
            "Settings: CPUS (4), MEM (4G), DISKS (PATH[:ro],... with PATH.trust, the programs of that disk that the kernel shall trust), NET=1, BOOT_ARGS (serial=0), MORE_BOOT_ARGS, SERIAL (serial.log),\n"
            "          WINDOWS (the program in the guest that tells about its windows; each one is shown as a window of this Mac),\n"
            "          SCREEN=plain (with WINDOWS, for a macOS 11 whose base was made without graphics drivers: a screen without a graphics card, which the guest's processors draw),\n"
            "          OLD_GRAPHICS=off (with --make-base: macOS 11 without the graphics drivers that it otherwise takes from macOS 11.4 or from its own full system; then SCREEN=plain. on: also with UVM_VMM_SECURE=1),\n"
            "          PICTURE (with WINDOWS: a file for the fullest picture of the guest's screen),\n"
            "          WRITES (a file, relative to VMDIR, that keeps the guest's changes to IMAGE for its next start; without it IMAGE is read-only. It belongs to one IMAGE, made with ROOM.\n"
            "          /dev/null: the guest can write too, and nothing is kept),\n"
            "          ROOT (disk, or memory to map IMAGE as a RAM disk), EVENTS_FD (one line of JSON when it starts and when it ends)\n"
            "          KEYS (process: each program has its own pointer-authentication keys for return addresses; shared: one set for all),\n"
            "          SECONDS (0: no limit; else the VM is powered off by force after so many), END_WITH_PARENT=1 (powered off by force once the program that started it is gone)\n"
            "Changes for speed, each can be taken back; UVM_VMM_SECURE=1 takes back all but the last. macOS 12 to 15 then counts as\n"
            "a restore system, so its Sandbox doesn't look for protected disks:\n"
            "          SIP=on (off), ROOT=memory (disk: the kernel's check of the root disk is skipped), NONCE_WAIT=on (off),\n"
            "          KEY_CALLS=all (needed: the kernel's calls for keys that this machine hasn't got are left out, two for each signed pointer of the libraries),\n"
            "          DRIVER_LIST=apple (short: the kernel reads a list of drivers without USB, Bluetooth and built-in keyboards),\n"
            "          PAGE_CHECKS=on (off: the kernel doesn't compare each page of a signed file with its checksum when the page is first read; the signature itself is checked as before),\n"
            "          MEMORY_AHEAD=0 (2048 with windows: so many MB are taken over from the Mac beside the start, by a processor that the guest doesn't know of),\n"
            "          STORAGE_WAIT=on (off: the key store opens after 50 ms without a storage that this machine doesn't have. Apps in a sandbox and macOS's list of apps wait for it)\n"
            "          CARD_COUNT=apple (mended: macOS 11's graphics driver counts each shared picture's memory once and not twice. As Apple has it, all windows go empty once a third of the VM's memory is counted)\n"
            "          CLOCK_WAIT=on (off: the VM has the clock device that macOS looks for at its start, and macOS gives further network cards no second to come. Without it the login waits 2 s after the kernel's start)\n"
            "Signals: TERM asks the guest to shut down, QUIT powers it off. Status: 0 powered off, 2 bad settings, 10 restarted, 11 the kernel\n"
            "panicked, 12 the VMM failed, 13 it couldn't start, 14 powered off by force\n");
    return VM_BAD_ARGUMENTS;
}

static const char *setting(const char *name, const char *other) {
    const char *v = getenv(name);
    return v && *v ? v : other;
}

static double wall_clock(void) { return NSDate.date.timeIntervalSince1970; }

static void tell(const char *text) {
    if (events >= 0) (void)!write(events, text, strlen(text));
}

/* "4G", "4096M" or a number of bytes, in MB. */
static uint64_t memory_mb(const char *s) {
    char *end;
    uint64_t v = strtoull(s, &end, 0);
    return *end == 'G' || *end == 'g' ? v << 10 : *end == 'M' || *end == 'm' ? v : v >> 20;
}

static int take_disks(const char *list) {
    char *all = strdup(list), *next = all;
    for (char *one; (one = strsep(&next, ", "));) {
        if (!*one) continue;
        size_t n = strlen(one);
        bool ro = n > 3 && !strcmp(one + n - 3, ":ro");
        if (ro) one[n - 3] = 0;
        char real[PATH_MAX];
        if (!realpath(one, real) || device_disk(one, ro)) return fprintf(stderr, "uvm-start: no disk %s\n", one), -1;
        also_trust(@(real));
    }
    free(all);
    return 0;
}

/* The VM's own number, 32 hex digits as on Intel. The guest's platform UUID and network address come from it. */
static uint64_t system_id(void) {
    char text[64] = "";
    int fd = open("system-id", O_RDONLY);
    if (fd < 0 || read(fd, text, sizeof text - 1) < 32) {
        for (int i = 0; i < 4; i++) snprintf(text + 8 * i, 9, "%08x", arc4random());
        close(fd);
        fd = open("system-id", O_WRONLY | O_CREAT | O_TRUNC, 0600);
        (void)!write(fd, text, 32);
    }
    close(fd);
    text[16] = 0;
    return strtoull(text, NULL, 16) | 1;
}

static int stop_vm(const char *dir) {
    char text[32] = "";
    int fd = chdir(dir) ? -1 : open("uvm-vmm.pid", O_RDONLY);
    pid_t pid = fd >= 0 && read(fd, text, sizeof text - 1) > 0 ? atoi(text) : 0;
    if (pid <= 1) return fprintf(stderr, "uvm-start: no VM in %s\n", dir), 1;
    kill(pid, SIGQUIT);
    for (int i = 0; i < 1000 && !kill(pid, 0); i++) usleep(10000);
    return kill(pid, 0) ? 0 : 1;
}

static int make_base(const char *dir) {
    char real[PATH_MAX];
    mkdir(dir, 0755);
    if (!realpath(dir, real)) return fprintf(stderr, "uvm-start: no folder %s\n", dir), 1;
    use_folder(@(real));
    return fetch_all(nil) || base_prepare(beside(@"")) || prepare_kernel();
}

static int go_to_background(char **argv) {
    int out[2];
    if (pipe(out)) return VM_NOT_RUN;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&fa, out[1], 1);
    posix_spawn_file_actions_adddup2(&fa, out[1], 2);
    posix_spawn_file_actions_adddup2(&fa, out[1], 3);
    posix_spawnattr_t at;
    posix_spawnattr_init(&at);
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT);
    setenv("EVENTS_FD", "3", 1);
    extern char **environ;
    pid_t pid;
    if (posix_spawn(&pid, beside(@"uvm-start").fileSystemRepresentation, &fa, &at, argv, environ)) return VM_NOT_RUN;
    close(out[1]);
    char text[1024];
    ssize_t n = read(out[0], text, sizeof text - 1);
    text[n > 0 ? n : 0] = 0;
    if (strstr(text, "\"started\"")) return printf("uvm-vmm %d: serial in %s/serial.log\n", (int)pid, argv[2]), 0;
    int status;
    fprintf(stderr, "%s", text);
    waitpid(pid, &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : VM_FAILED;
}

typedef struct { machine m; uint8_t *ram; boot_layout l; vm_options o; FILE *serial; const char *dir; int told; } running;
static running *now_running;
static void leave_recovery(int how) { if (now_running && !not_recovery(now_running->ram, &now_running->l)) (void)!write(2, "the kind of system isn't known\n", 31); }

static void on_signals(void) {
    static dispatch_source_t kept[2];
    static const int all[2] = {SIGTERM, SIGQUIT};
    signal(SIGINT, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
    signal(SIGUSR2, leave_recovery);
    signal(SIGUSR1, SIG_IGN);
    if (setting("WINDOWS", NULL)) {
        static dispatch_source_t shown;
        shown = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, dispatch_get_global_queue(0, 0));
        dispatch_source_set_event_handler(shown, ^{ windows_shown(^{ close(open("shown.done", O_WRONLY | O_CREAT, 0600)); }); });
        dispatch_resume(shown);
    }
    for (int i = 0; i < 2; i++) {
        signal(all[i], SIG_IGN);
        kept[i] = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)all[i], 0, dispatch_get_global_queue(0, 0));
        dispatch_source_set_event_handler(kept[i], i ? ^{ vm_stop(VM_FORCED_OFF, "powered off by force"); }
                                                     : ^{ char out[64]; ask_run(vsock, 3, 7070, "{\"op\":\"shutdown\"}", out, sizeof out, 2000);
                                                          sleep(10); vm_stop(VM_FORCED_OFF, "the guest didn't power off within 10 s"); });
        dispatch_resume(kept[i]);
    }
}


static int until_end(running *r) {
    char text[256];
    now_running = r;
    int how = vm_boot(&r->m, r->ram, &r->l, &r->o);
    fclose(r->serial);
    fflush(stdout);
    unlink("uvm-vmm.pid");
    if (how == VM_NOT_RUN) dprintf(r->told, "uvm-start: the devices can't be made, see %s/vmm.err\n", r->dir);
    snprintf(text, sizeof text, "{\"event\":\"exited\",\"code\":%d,\"signal\":0,\"time\":%.6f}\n", how, wall_clock());
    tell(text);
    return how;
}

static int log_fd = 2;
static void mark(const char *text) { if (getenv("UVM_CLICK")) mark_at(log_fd, wall_ms(), text); }

static void said(double at, const char *text, bool picture) {
    static bool written;
    if (getenv("UVM_CLICK")) mark_at(log_fd, at, text);
    if (!picture || written) return;
    written = true;
    [[NSString stringWithFormat:@"%.3f", at] writeToFile:@"first-picture" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void ready(void) { close(open("windows-ready", O_WRONLY | O_CREAT, 0600)); }

/* The tests take this line as the proof that the guest's own driver draws, whatever its pictures look like. */
static void frame(void *surface) {
    static atomic_flag drawn = ATOMIC_FLAG_INIT;
    if (gfx_frames() && !atomic_flag_test_and_set(&drawn)) mark("macOS shows pictures on the graphics card");
    windows_frame(surface);
}

static void *beside_windows(void *r) {
    int code = until_end(r);
    windows_end();
    _exit(code);
}

int start_vm(int argc, char **argv) {
    char image[PATH_MAX], dir[PATH_MAX], text[256];
    if (argc == 2 && !strcmp(argv[1], "--here")) return 0;
    if (argc == 4 && !strcmp(argv[1], "--app")) return windows_for_app(argv[2], atoi(argv[3]));
    if (argc == 3 && !strcmp(argv[1], "--stop")) return stop_vm(argv[2]);
    if (argc == 3 && !strcmp(argv[1], "--make-base")) return make_base(argv[2]);
    if (argc != 3 || argv[1][0] == '-') return usage();
    if (!getenv("EVENTS_FD") && !getenv("FOREGROUND")) return go_to_background(argv);
    if (getenv("UVM_CLICK")) mark_at(2, born_ms(), "macOS made uvm-start");
    mark("its first line runs");
    events = atoi(setting("EVENTS_FD", "-1"));
    if (events >= 0) events = fcntl(events, F_DUPFD_CLOEXEC, 10);

    pid_t parent = getppid();
    if (getenv("END_WITH_PARENT")) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        while (getppid() == parent) sleep(1);
        vm_stop(VM_FORCED_OFF, "the program that started it is gone");
    });

    bool secure = !strcmp(setting("UVM_VMM_SECURE", "0"), "1");
    bool memory_root = !strcmp(setting("ROOT", secure ? "memory" : "disk"), "memory"), own_keys = !strcmp(setting("KEYS", "process"), "process");
    bool sip = !strcmp(setting("SIP", secure ? "on" : "off"), "on"), nonce_wait = !strcmp(setting("NONCE_WAIT", secure ? "on" : "off"), "on");
    bool storage_wait = !strcmp(setting("STORAGE_WAIT", "off"), "on");
    bool clock_wait = !strcmp(setting("CLOCK_WAIT", secure ? "on" : "off"), "on");
    bool counted_twice = !strcmp(setting("CARD_COUNT", secure ? "apple" : "mended"), "apple");
    bool check_pages = !strcmp(setting("PAGE_CHECKS", secure ? "on" : "off"), "on");
    const char *list = setting("DRIVER_LIST", secure ? "apple" : "short");
    bool with_net = getenv("NET") && *getenv("NET");
    const char *windows = setting("WINDOWS", NULL);
    bool plain = !strcmp(setting("SCREEN", "metal"), "plain");
    uint64_t mb = memory_mb(setting("MEM", "4G"));
    int cpus = atoi(setting("CPUS", "4"));
    mkdir(argv[2], 0755);
    if (!realpath(argv[1], image)) return fprintf(stderr, "uvm-start: no image %s\n", argv[1]), VM_BAD_ARGUMENTS;
    if (!realpath(argv[2], dir)) return fprintf(stderr, "uvm-start: no folder %s\n", argv[2]), VM_BAD_ARGUMENTS;
    if (cpus < 1 || cpus > 16 || mb < 1024 || mb > 1 << 20) return fprintf(stderr, "uvm-start: CPUS or MEM is out of range\n"), VM_BAD_ARGUMENTS;
    const char *writes = setting("WRITES", NULL);
    if (writes && memory_root) return fprintf(stderr, "uvm-start: WRITES needs ROOT=disk\n"), VM_BAD_ARGUMENTS;
    char thrown[PATH_MAX] = "";
    if (writes && !strcmp(writes, "/dev/null")) snprintf(thrown, sizeof thrown, "%s/writes.thrown-away", dir), unlink(thrown), writes = thrown;
    if (writes ? device_kept_disk(image, writes) : !memory_root && device_disk(image, true)) return fprintf(stderr, "uvm-start: no disk %s\n", image), VM_BAD_ARGUMENTS;
    if (take_disks(setting("DISKS", ""))) return VM_BAD_ARGUMENTS;
    use_folder(@(image).stringByDeletingLastPathComponent);
    use_base(@(image));
    if (chdir(dir)) return VM_BAD_ARGUMENTS;
    FILE *serial = fopen(setting("SERIAL", "serial.log"), "w");
    if (!serial) return fprintf(stderr, "uvm-start: the console's file can't be written\n"), VM_BAD_ARGUMENTS;
    snprintf(vsock, sizeof vsock, "%s/vsock", dir);
    mkdir(vsock, 0700);

    struct stat written;
    bool check = writes && !stat(writes, &written) && written.st_size;
    uint64_t id = system_id();
    int notes = open("vmm.err", O_WRONLY | O_CREAT | O_TRUNC, 0644), told = dup(2);
    log_fd = told;
    dup2(notes, 1);
    if (with_net && device_network(vsock, id)) return fprintf(stderr, "uvm-start: the network can't start\n"), VM_NOT_RUN;

    NSString *args = [NSString stringWithFormat:@"%s%s%s%s%s%s%s%s%s %s %s %s %s %s%s", KERNEL_NEEDS, !strcmp(list, "short") ? " +short-list" : " +apple-list", !windows ? "" : plain ? " +plain uvm.launchd=1" : " +gfx uvm.launchd=1", sip ? " +sip" : "", check_pages ? " +check-pages" : "", nonce_wait ? " +sleep" : "", storage_wait ? "" : " +no-storage", clock_wait ? "" : " +clock-now", counted_twice ? " +counted-twice" : "", memory_root ? "+base" : "+base-disk", setting("BOOT_ARGS", "serial=0"),
                      with_net ? "" : "uvm.net=0", device_count() > !memory_root ? "" : "uvm.disks=0", check ? "uvm.check=1 " : "", setting("MORE_BOOT_ARGS", "")];
    int points[2], pixels = 0;
    /* How macOS 11 draws for a fine screen, see two.h in window. */
    bool fine = plain && windows && !strcmp(setting("DOTS", ""), "made") && sscanf(setting("UVM_SCREEN", ""), "%dx%d@%d", &points[0], &points[1], &pixels) == 3 && pixels == 2;
    if (fine) args = [args stringByAppendingFormat:@" uvm.two=%dx%d", points[0], points[1]];
    NSSize screen = {0, 0};
    int dots = 1;
    if (windows) {
        /* The first question to macOS about its screens takes 25 ms, so the app, which knows the answer, passes it on. */
        if (sscanf(setting("UVM_SCREEN", ""), "%lfx%lf@%d", &screen.width, &screen.height, &dots) != 3 && windows_possible())
            screen = NSScreen.mainScreen.frame.size, dots = NSScreen.mainScreen.backingScaleFactor > 1 ? 2 : 1;
        if (screen.width < 800 || screen.height < 600 || screen.width > 16384 || screen.height > 16384) screen = NSMakeSize(1440, 900);
        if (plain && !fine) screen = NSMakeSize(1920, 1080); /* the display that macOS 11.0 to 11.3 make up for themselves, see mirror.h */
        dots = dots == 2 && (!plain || fine) ? 2 : 1;
    }
    if (windows && !plain && dots == 2) args = [args stringByAppendingString:@" +fine"];
    int limit = atoi(setting("SECONDS", "0"));
    if (limit > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, limit * (int64_t)NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ vm_stop(VM_FORCED_OFF, "its time is up"); });
    static running r;
    old_machine = old_kernel(in_cache(@"kernel.raw").fileSystemRepresentation);
    if (old_machine) args = [args stringByAppendingFormat:@" uvm.clock=%lld", (long long)(wall_clock() * 1000)]; /* its kernel reads no clock chip that we have */
    vm_defaults(&r.m, mb, cpus);
    r.m.minimal_tree = true;
    vm_pci(&r.m);
    make_room(&r.m, args.UTF8String);
    bool mapped = kernel_prepared(); /* uvm also starts bases that an earlier version of this program prepared */
    if (load(&r.m, args.UTF8String, 1 + arc4random_uniform(15), id, true, mapped, &r.ram, &r.l)) return VM_BAD_ARGUMENTS;
    mark("the kernel and its parts are in the VM's memory");
    vm_create(&r.m, r.ram);
    if (*thrown) unlink(thrown);
    mark("the VM is made");
    on_signals();

    int pid_file = open("uvm-vmm.pid", O_WRONLY | O_CREAT | O_TRUNC, 0644);
    dprintf(pid_file, "%d\n", getpid());
    close(pid_file);
    dup2(notes, 2);
    r.o = (vm_options){.quiet = true, .shared_keys = !own_keys, .ahead_mb = atoi(setting("MEMORY_AHEAD", windows && !secure ? "2048" : "0")), .all_key_calls = !strcmp(setting("KEY_CALLS", secure ? "all" : "needed"), "all"), .kernel_mapped = mapped, .vsock_dir = vsock, .serial = serial, .add_devices = devices_add, .graphics = windows && !plain, .plain = windows && plain};
    r.serial = serial, r.dir = dir, r.told = told;
    if (windows) {
        r.o.width = (int)screen.width * dots;
        r.o.height = (int)screen.height * dots;
        r.o.per_inch = 110 * dots;
        r.o.frame = frame;
        if (!plain && !getenv("UVM_FULL")) windows_resize = gfx_resize; /* a full system looks after its display itself */
        r.o.pointer = windows_pointer;
        r.o.picture = setting("PICTURE", NULL);
    }
    snprintf(text, sizeof text, "{\"event\":\"started\",\"pid\":%d,\"system_id\":\"%016llx\",\"time\":%.6f}\n", getpid(), id, wall_clock());
    tell(text);
    if (!windows) return until_end(&r);
    pthread_t vm;
    pthread_create(&vm, NULL, beside_windows, &r);
    windows_said = said;
    windows_ready = ready;
    windows_folder = folder_for;
    windows_apart = true;
    windows_first = setting("UVM_FIRST", NULL);
    windows_run(vsock, windows);
    return VM_FAILED;
}

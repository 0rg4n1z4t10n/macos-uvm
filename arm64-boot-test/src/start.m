#import "base.h"
#import "image.h"
#import "start.h"
#include "../pci/pci.h"
#include "ask.h"
#include "hv.h"
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define KERNEL_NEEDS "-restore -noprogress -nobsdmgroot"
#define MAX_DISKS 12

static struct { char path[PATH_MAX]; bool read_only; } disks[MAX_DISKS];
static int ndisks, events = -1;
static char vsock[PATH_MAX], net[2][PATH_MAX];
static uint8_t mac[6];

static int usage(void) {
    fprintf(stderr,
            "usage: uvm-start IMAGE VMDIR       start the VM and stay until it ends, or in the background without EVENTS_FD and FOREGROUND\n"
            "       uvm-start --stop VMDIR      power it off\n"
            "       uvm-start --make-base DIR   DIR/base.img and what belongs to it, from Apple's restore image\n"
            "IMAGE is base.img of such a folder. VMDIR keeps system-id, serial.log, vmm.err, uvm-vmm.pid and vsock/.\n"
            "Settings: CPUS (4), MEM (4G), DISKS (PATH[:ro],...), NET=1, BOOT_ARGS (serial=0), MORE_BOOT_ARGS, SERIAL (serial.log),\n"
            "          ROOT (disk, or memory to map IMAGE as a RAM disk), EVENTS_FD (one line of JSON when it starts and when it ends)\n"
            "Signals: TERM asks the guest to shut down, QUIT powers it off. Status: 0 powered off, 2 bad settings, 10 restarted, 11 the kernel\n"
            "panicked, 12 the VMM failed, 13 it couldn't start, 14 powered off by force\n");
    return VM_BAD_ARGUMENTS;
}

static const char *setting(const char *name, const char *other) {
    const char *v = getenv(name);
    return v && *v ? v : other;
}

static NSString *beside(NSString *name) {
    char path[PATH_MAX], real[PATH_MAX];
    uint32_t n = sizeof path;
    _NSGetExecutablePath(path, &n);
    return [@(realpath(path, real) ?: path).stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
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
        if (ndisks == MAX_DISKS || !realpath(one, disks[ndisks].path)) return fprintf(stderr, "uvm-start: no disk %s\n", one), -1;
        disks[ndisks++].read_only = ro;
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

static int add_devices(void) {
    for (int i = 0; i < ndisks; i++)
        if (pci_add_disk(disks[i].path, disks[i].read_only)) return -1;
    return net[0][0] ? pci_add_net_at(net[0], net[1], mac) : 0;
}

/* The shell ends the switch when this process is gone, however it ended. */
static int start_switch(void) {
    int alive[2];
    if (pipe(alive)) return -1;
    fcntl(alive[1], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, alive[0], 0);
    posix_spawn_file_actions_addopen(&fa, 1, "net.log", O_WRONLY | O_CREAT | O_TRUNC, 0644);
    posix_spawn_file_actions_adddup2(&fa, 1, 2);
    if (alive[0]) posix_spawn_file_actions_addclose(&fa, alive[0]);
    if (events > 2) posix_spawn_file_actions_addclose(&fa, events);
    char at[PATH_MAX + 16];
    snprintf(at, sizeof at, "unixgram://%s", net[0]);
    char *argv[] = {"sh", "-c", "\"$0\" -listen-vfkit \"$1\" -ssh-port -1 < /dev/null & read gone; kill $!", (char *)beside(@"gvproxy").fileSystemRepresentation, at, NULL};
    extern char **environ;
    pid_t pid;
    unlink(net[0]);
    int bad = posix_spawn(&pid, "/bin/sh", &fa, NULL, argv, environ);
    close(alive[0]);
    return bad;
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

static void on_signals(void) {
    static dispatch_source_t kept[2];
    static const int all[2] = {SIGTERM, SIGQUIT};
    signal(SIGINT, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
    for (int i = 0; i < 2; i++) {
        signal(all[i], SIG_IGN);
        kept[i] = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)all[i], 0, dispatch_get_global_queue(0, 0));
        dispatch_source_set_event_handler(kept[i], i ? ^{ vm_stop(VM_FORCED_OFF, "powered off by force"); }
                                                     : ^{ char out[64]; ask_run(vsock, 3, 7070, "{\"op\":\"shutdown\"}", out, sizeof out, 2000); });
        dispatch_resume(kept[i]);
    }
}

int start_vm(int argc, char **argv) {
    char image[PATH_MAX], dir[PATH_MAX], text[256];
    if (argc == 3 && !strcmp(argv[1], "--stop")) return stop_vm(argv[2]);
    if (argc == 3 && !strcmp(argv[1], "--make-base")) return make_base(argv[2]);
    if (argc != 3 || argv[1][0] == '-') return usage();
    if (!getenv("EVENTS_FD") && !getenv("FOREGROUND")) return go_to_background(argv);
    events = atoi(setting("EVENTS_FD", "-1"));
    if (events >= 0) fcntl(events, F_SETFD, FD_CLOEXEC);

    bool memory_root = !strcmp(setting("ROOT", "disk"), "memory"), with_net = getenv("NET") && *getenv("NET");
    uint64_t mb = memory_mb(setting("MEM", "4G"));
    int cpus = atoi(setting("CPUS", "4"));
    mkdir(argv[2], 0755);
    if (!realpath(argv[1], image)) return fprintf(stderr, "uvm-start: no image %s\n", argv[1]), VM_BAD_ARGUMENTS;
    if (!realpath(argv[2], dir)) return fprintf(stderr, "uvm-start: no folder %s\n", argv[2]), VM_BAD_ARGUMENTS;
    if (cpus < 1 || cpus > 16 || mb < 1024 || mb > 1 << 20) return fprintf(stderr, "uvm-start: CPUS or MEM is out of range\n"), VM_BAD_ARGUMENTS;
    if (!memory_root) strcpy(disks[ndisks].path, image), disks[ndisks++].read_only = true;
    if (take_disks(setting("DISKS", ""))) return VM_BAD_ARGUMENTS;
    use_folder(@(image).stringByDeletingLastPathComponent);
    if (chdir(dir)) return VM_BAD_ARGUMENTS;
    FILE *serial = fopen(setting("SERIAL", "serial.log"), "w");
    if (!serial) return fprintf(stderr, "uvm-start: the console's file can't be written\n"), VM_BAD_ARGUMENTS;
    snprintf(vsock, sizeof vsock, "%s/vsock", dir);
    mkdir(vsock, 0700);

    uint64_t id = system_id();
    int notes = open("vmm.err", O_WRONLY | O_CREAT | O_TRUNC, 0644), told = dup(2);
    dup2(notes, 1);
    if (with_net) {
        snprintf(net[0], sizeof net[0], "%s/net.sock", vsock);
        snprintf(net[1], sizeof net[1], "%s/card.sock", vsock);
        mac[0] = 0x52;
        for (int i = 1; i < 6; i++) mac[i] = (uint8_t)(id >> 8 * i);
        if (start_switch()) return fprintf(stderr, "uvm-start: the network can't start\n"), VM_NOT_RUN;
    }

    NSString *args = [NSString stringWithFormat:@"%s %s %s %s %s %s", KERNEL_NEEDS, memory_root ? "+base" : "+base-disk", setting("BOOT_ARGS", "serial=0"),
                      with_net ? "" : "uvm.net=0", ndisks > !memory_root ? "" : "uvm.disks=0", setting("MORE_BOOT_ARGS", "")];
    machine m;
    boot_layout l;
    uint8_t *ram;
    vm_defaults(&m, mb, cpus);
    m.minimal_tree = true;
    vm_pci(&m);
    make_room(&m, args.UTF8String);
    bool mapped = !access(in_cache(@"kernel-placed.raw").fileSystemRepresentation, R_OK);
    if (load(&m, args.UTF8String, 1 + arc4random_uniform(15), id, true, mapped, &ram, &l)) return VM_BAD_ARGUMENTS;
    vm_create(&m, ram);
    on_signals();

    int pid_file = open("uvm-vmm.pid", O_WRONLY | O_CREAT | O_TRUNC, 0644);
    dprintf(pid_file, "%d\n", getpid());
    close(pid_file);
    dup2(notes, 2);
    vm_options o = {.quiet = true, .shared_keys = true, .kernel_mapped = mapped, .vsock_dir = vsock, .serial = serial, .add_devices = add_devices};
    snprintf(text, sizeof text, "{\"event\":\"started\",\"pid\":%d,\"system_id\":\"%016llx\",\"time\":%.6f}\n", getpid(), id, wall_clock());
    tell(text);
    int how = vm_boot(&m, ram, &l, &o);
    fclose(serial);
    fflush(stdout);
    unlink("uvm-vmm.pid");
    if (how == VM_NOT_RUN) dprintf(told, "uvm-start: the devices can't be made, see %s/vmm.err\n", dir);
    snprintf(text, sizeof text, "{\"event\":\"exited\",\"code\":%d,\"signal\":0,\"time\":%.6f}\n", how, wall_clock());
    tell(text);
    return how;
}

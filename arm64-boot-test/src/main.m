#import "remote.h"
#include "bridge.h"
#ifdef LAB
#include "lab.h"
#endif
#import "base.h"
#import "image.h"
#import "start.h"
#import "../full/full.h"
#import "../full/quick.h"
#import "../full/tests.h"
#include "ask.h"
#include "devices.h"
#ifndef PREVIEW
#include "wish.h"
#endif
#include "../window/host.h"
#include "take.h"
#include "stamp.h"
#include "dt.h"
#include "own.h"
#include "../old/place.h"
#include "rules.h"
#include "use.h"
#ifdef __arm64__
#include "hv.h"
#endif
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <mach-o/dyld.h>
#include <stdatomic.h>
#include <spawn.h>
#include <sys/clonefile.h>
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

/* The card in our own process keeps its compiled programs, in Apple's own it doesn't. Before 0.0.36 it was at level 1 here, without blurred materials
 * (docs/apple-silicon/decisions.md). */
#define CARD "frames=1"
#define CARD_LEVEL_1 "frames=1,deviceFeatureLevel=1"
#define CARD_APART "frames=1,enableProcessIsolation=1,deviceFeatureLevel=0"

static int usage(void) {
    fprintf(stderr, "usage: uvm-boot-test check | report | open terminal|disk-utility|startup-disk|repair-assistant|calculator|web-browser|safari|whole|app:PATH [MACOS VERSION] | get|apps MACOS VERSION | delete MACOS VERSION [all] | full get|open|delete MACOS VERSION [APP] | full run MACOS VERSION COMMAND | full trial MACOS VERSION [ROUNDS] | tests FOLDER recovery:MACOS VERSION|full:MACOS VERSION... | probe | fetch [URL] | tree [NODE] | prepare PROGRAM | clean\n"
                    "       uvm-boot-test boot [--log] [--cpus N] [--memory MB] [--seconds N] [--check-us N] [--args \"BOOT ARGS\"]\n"
                    "                          [--process-keys] [--full-tree] [--map-disk] [--map-kernel] [--command] [--show]\n"
                    "       uvm-boot-test tunnel-set-up NAME | tunnel-remove | remote \"PUBLIC KEY\"\n"
                    "       OLD_GRAPHICS=off starts macOS 11 without the graphics drivers that it takes from macOS 11.4 or from its own full system, and OLD_GRAPHICS=on with them where no Mac has tried that yet\n"
                    "       uvm-boot-test plan                         what each line of the report starts\n"
                    "       uvm-boot-test place DIR CPUS [BOOT ARGS]   write the loaded memory for QEMU's virt machine\n");
    return 64;
}

#ifdef __arm64__
/* One way to start the VM. The report builds its options from this, and the started tool says which it understood. */
typedef struct {
    const char *label;
    int cpus, mem, check_us;
    bool log, own_keys, full_tree, map_disk, map_kernel, command;
    const char *words;
    enum { RESTORE_DISK, BASE_ON_DISK, BASE_IN_MEMORY } root;
    bool cold, net;
    int layers;
    const char *screen; /* the graphics card, Apple's launchd and window server, a browser: "none" or "WIDTHxHEIGHT" */
    const char *card; /* changes to the graphics card's description: "name=value,..." */
    bool check; /* the short list of commands, which looks at the drawing first */
    bool keys; /* no window, only the key store */
} variant;

static const char *root_names[] = {"restore", "disk", "memory"};

static NSString *describe(const variant *v) {
    return [NSString stringWithFormat:@"%d cpu, %d MB, %s, keys %s, %s, disk %s, kernel %s, first process %s, checks every %d us, root %s%s, network %s, %d layers, screen %s, card %s%s, extra \"%s\"",
            v->cpus, v->mem, v->log ? "log" : "quiet", v->own_keys ? "per process" : "shared", v->full_tree ? "every device" : "needed devices",
            v->map_disk ? "mapped" : "copied", v->map_kernel ? "mapped" : "copied", v->command ? "ours" : "Apple's", v->check_us, root_names[v->root], v->cold ? " read anew" : "",
            v->net ? "yes" : "no", v->layers, v->screen ?: "not asked for", v->card ?: "as always", v->check ? ", drawing first" : v->keys ? ", key store" : "", v->words ?: ""];
}

static NSArray<NSString *> *options_of(const variant *v) {
    NSMutableArray *a = [@[@"boot", @"--cpus", @(v->cpus).stringValue, @"--memory", @(v->mem).stringValue, @"--check-us", @(v->check_us).stringValue] mutableCopy];
    if (v->log) [a addObject:@"--log"];
    if (v->own_keys) [a addObject:@"--process-keys"];
    if (v->full_tree) [a addObject:@"--full-tree"];
    if (v->map_disk) [a addObject:@"--map-disk"];
    if (v->map_kernel) [a addObject:@"--map-kernel"];
    if (v->command) [a addObject:@"--command"];
    if (v->root) [a addObjectsFromArray:@[@"--root", @(root_names[v->root])]];
    if (v->cold) [a addObject:@"--cold"];
    if (v->net) [a addObject:@"--network"];
    if (v->layers) [a addObjectsFromArray:@[@"--layers", @(v->layers).stringValue]];
    if (v->screen) [a addObjectsFromArray:@[@"--screen", @(v->screen)]];
    if (v->card) [a addObjectsFromArray:@[@"--card", @(v->card)]];
    if (v->check) [a addObject:@"--check"];
    if (v->keys) [a addObject:@"--keys"];
    if (v->words) [a addObjectsFromArray:@[@"--args", @(v->words)]];
    return a;
}

#define SHELL(line) "{\"op\":\"exec\",\"argv\":[\"/bin/sh\",\"-c\",\"" line "\"]}"
#define FETCH(url) SHELL("curl -sS -m 20 -o /dev/null -w 'http %{http_code}, name after %{time_namelookup} s, all after %{time_total} s' " url)
static const vm_command steps[] = {
    {"first_command", "{\"op\":\"exec\",\"argv\":[\"/bin/echo\",\"hello from macOS\"]}", 5000},
    /* What the web answer waits for before curl counts: the shell, then curl's libraries. */
    {"shell", SHELL("true"), 5000},
    {"curl_itself", SHELL("curl --version | head -c 20; curl -V > /dev/null"), 25000},
    {"first_web_answer", FETCH("http://captive.apple.com/"), 25000},
    {"https_answer", FETCH("https://www.apple.com/"), 25000},
    {"addresses", SHELL("cat /var/run/uvm-init.txt /var/run/uvm-net.txt; ifconfig en0"), 5000},
};
#define BIN "/Volumes/layer-1/bin/"
/* Starts an app of recovery by its name, whichever folder it's in, and tells it that this is recovery, as launchd tells its own programs. With stderr come the notes that would go to the log. */
#define OPEN(app) "export __OSINSTALL_ENVIRONMENT=1 HOME=/var/root OS_ACTIVITY_DT_MODE=enable UVM_LOOK=1; IFS=; a=$(ls -d /System/Applications/" app ".app /System/Applications/Utilities/" app ".app " \
                  "/Applications/Utilities/" app ".app /Volumes/layer-1/" app ".app 2>/dev/null | head -1); test $a || { echo not in this system; exit 9; }; cd /; " BIN "uvm-where --run $(ls -d $a/Contents/MacOS/* | head -1)"
/* Web Browser since macOS 26, Safari before. */
#define BROWSER "Web*.app /Applications/Safari"
/* Programs hear that this is recovery, as it is. Some that don't come from it want otherwise, but then the containers' keeper ends at once unless it runs already, and symbols are
 * missing. UVM_NOT_RECOVERY=1 changes it. */
/* UVM_SYSTEM=1, a lab switch: a full system stands in recovery's place (full/in-recovery), whose keeper of the containers needs no second start. */
static bool not_as_recovery(void) {
    const char *said = getenv("UVM_NOT_RECOVERY");
    return said && *said == '1';
}
#define KEEPER SHELL("for s in com.apple.containermanagerd.system com.apple.containermanagerd; do launchctl kickstart system/$s; done 2>&1; sleep 1; launchctl list | grep containerm")

/* The VM has no sound device, and with the full system's libraries the sound server ends at every start, since recovery lacks its plug-ins. WebKit waits for it, and Safari then shows
 * empty pages. Without the service programs hear at once that there is no sound. */
#define NO_SOUND SHELL("launchctl bootout system/com.apple.audio.coreaudiod")

/* launchd in recovery gives every program __OSINSTALL_ENVIRONMENT, and with it a question about Touch ID, which Safari asks, ends the program. */
#define SAFARI "unset __OSINSTALL_ENVIRONMENT; export HOME=/var/root OS_ACTIVITY_DT_MODE=enable UVM_LOOK=1; exec " BIN "uvm-where --run /System/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari"
#define TO_FILE(command, file) "( " command " > " file " 2>&1; n=$?; echo >> " file "; echo ended with $n >> " file ") > /dev/null 2>&1 & "
#define SERVER_RUNS "{\"op\":\"exec\",\"argv\":[\"" BIN "uvm-window\",\"--ready\"]}"
#define DOCK_THERE "{\"op\":\"exec\",\"argv\":[\"" BIN "uvm-window\",\"--dock\"]}"
#define PICTURE SHELL(BIN "uvm-window --picture /private/tmp/p")
#define PICTURE_FILE SHELL("cat /private/tmp/p; rm /private/tmp/p")
/* What a program without a window waits for. */
#define STUCK SHELL("ps -axo pid,etime,time,command | cut -c1-140; " BIN "uvm-where Terminal Utility Calculator Browser Safari WebKit secinitd containermanagerd 2>&1 | head -c 60000")
/* A click in the middle of the window, then "touch /tmp/typed" and Return, on the same way as from the host's window. */
#define TYPE "sleep 2; ( set -- $w; echo mouse 1 0 1 $(($4 + $6 / 2)) $(($5 + $7 / 2)) 0; echo mouse 2 0 1 $(($4 + $6 / 2)) $(($5 + $7 / 2)) 0; sleep 0.5; " \
             "for k in 17 31 32 8 4 49 44 17 46 35 44 17 16 35 14 2 36; do echo key $k 1 0; echo key $k 0 0; done; sleep 1 ) | " BIN "uvm-window > /dev/null; " \
             "ls /private/tmp/typed > /dev/null 2>&1 && echo typed command ran || echo typed command did not run; "
/* Up to 10 s for a window, else where the app stands. Then the app is ended. */
#define TRY(app, word, then) SHELL(TO_FILE("( " OPEN(app) " )", "/private/tmp/s") "w=$(" BIN "uvm-window --wait 10) && { echo $w; " then "true; } || { echo no window; " BIN "uvm-where " word " secinitd 2>&1 | head -c 20000; }; " \
                             "sleep 1; " BIN "uvm-window --picture /private/tmp/p; tail -c 3000 /private/tmp/s; ps -axo pid,command | grep [.]app/Contents/MacOS | while read p c; do kill -9 $p; done; sleep 0.5")
#define JOURNAL SHELL("grep -vE 'com.apple.logd|opendirectoryd|diskarbitrationd|Last log' /private/var/log/com.apple.xpc.launchd/launchd.log | tail -60 | cut -c1-220; ls /Library/Logs/DiagnosticReports")
static vm_command window_steps[] = {
    {"first_command", "{\"op\":\"exec\",\"argv\":[\"/bin/echo\",\"hello from macOS\"]}", 30000},
    {"window_server", SERVER_RUNS, 20000, .again = true},
    {"drawing", SHELL(BIN "uvm-draw metal window"), 60000},
    {"own_window", SHELL("export HOME=/var/root; " TO_FILE(BIN "hello 10", "/private/tmp/h") "for i in $(seq 500); do grep -q ^shown /private/tmp/h && break; sleep 0.02; done; cat /private/tmp/h"), 30000},
    {"guest_picture", SHELL("sleep 1; " BIN "uvm-window --picture /private/tmp/p"), 20000},
    {"guest_picture_file", PICTURE_FILE, 5000},
    {"own_window_end", SHELL("sleep 9; tail -14 /private/tmp/h"), 20000},
    {"apps", SHELL("ls -d /System/Applications/*.app /System/Applications/Utilities/*.app"), 5000},
    {"terminal", TRY("Terminal", "Terminal", TYPE), 40000},
    {"terminal_picture_file", PICTURE_FILE, 5000},
    {"disk_utility", TRY("Disk*Utility", "Utility", ""), 40000},
    {"web_browser", TRY("Web*", "Browser", ""), 40000},
    {"processes", STUCK, 30000},
    {"journal", JOURNAL, 20000},
    {"window_server_says", SHELL("tail -c 20000 /private/tmp/window-server"), 5000},    /* Last, since under emulation the VM's program ended right when this began. */
    {"translated_program", SHELL(BIN "uvm-draw shader"), 20000},
};
/* Where the window server waits, without the threads that have nothing to do. */
#define SERVER_SAYS SHELL("grep -vE 'BackBoard|ApplePCIe|DisplayContainerID' /private/tmp/window-server | cut -c12-230 | head -70")
#define SERVER_WAITS SHELL(BIN "uvm-where WindowServer uvm-window 2>&1 | grep -vE 'wqthread|workq|sigsuspend|_pthread_start|thread_start' | cut -c1-110")
/* The same two at two moments of an app's start: where it waits, and what it said since the last time. */
#define SERVER_LOG "/private/tmp/window-server"
#define APP_WAITS SHELL(BIN "uvm-where .app/Contents/MacOS/ 2>&1 | cut -c1-110")
#define SERVER_NEWS SHELL("n=$(cat /private/tmp/n 2>/dev/null || echo 0); grep -c '' " SERVER_LOG " > /private/tmp/n; tail -n +$((n + 1)) " SERVER_LOG " | grep -vE 'BackBoard|ApplePCIe|DisplayContainerID' | cut -c12-230 | head -50")
static vm_command check_steps[] = {
    {"first_command", "{\"op\":\"exec\",\"argv\":[\"/bin/echo\",\"hello from macOS\"]}", 30000},
    {"open_folder", SHELL("chmod 1777 /private/tmp; ls -ld /private/tmp"), 5000},
    {"window_server", SERVER_RUNS, 20000, .again = true},
    {"drawing", SHELL(BIN "uvm-draw window"), 30000},
    {"window_server_waits", SERVER_WAITS, 10000},
    {"terminal", TRY("Terminal", "Terminal", TYPE), 30000},
    {"terminal_picture_file", PICTURE_FILE, 5000},
    {"window_server_later", SHELL("sleep 25"), 30000},
    {"drawing_again", SHELL(BIN "uvm-draw window"), 30000},
    {"title_bar", SHELL(BIN "uvm-draw titlebar"), 30000},
    {"window_server_waits_now", SERVER_WAITS, 10000},
    {"window_server_says", SERVER_SAYS, 5000},
};
#define COUNT(a) ((int)(sizeof(a) / sizeof *(a)))

/* NAME.jpg from the text that the guest sent. */
static void picture_from(NSString *name) {
    NSString *text = in_cache([name stringByAppendingString:@".b64"]);
    NSData *d = [[NSData alloc] initWithBase64EncodedString:[NSString stringWithContentsOfFile:text encoding:NSUTF8StringEncoding error:nil] ?: @"" options:NSDataBase64DecodingIgnoreUnknownCharacters];
    unlink(text.fileSystemRepresentation);
    if (d.length) [d writeToFile:in_cache([name stringByAppendingString:@".jpg"]) atomically:YES];
}

static NSString *layer_path(int i) { return in_cache([NSString stringWithFormat:@"layer-%d.img", i]); }

static bool keeps(void);
static NSString *kept(const char *what, const char *app, const char *how);
static NSString *rules(void) { return kept("rules", "all", ""); }

/* A small disk with one script on the agent's PATH, the programs for windows and the translated sandbox rules. */
static int layer_make(int i);
static int make_layer(int i) {
    NSString *name = [NSString stringWithFormat:@"layer-%d", i];
    NSMutableArray *files = [@[own_file()] mutableCopy];
    for (NSString *n in @[@"hello", @"uvm-window", @"uvm-draw", @"uvm-where", @"uvm-ahead", @"uvm-any", @"uvm-bar.dylib", @"uvm-remote", @"ios-hello"]) [files addObject:beside(n)];
    for (NSString *n in @[@"Info.plist", @"MacOS/Calculator", @"_CodeSignature/CodeResources"]) [files addObject:[@"/System/Applications/Calculator.app/Contents/" stringByAppendingString:n]];
    [files addObjectsFromArray:@[layer_path(i), [layer_path(i) stringByAppendingString:@".trust"]]];
    if (keeps() && base_keeps_rules()) [files addObject:rules()];
    if (as_before(name, files, @"")) return 0;
    int bad = layer_make(i);
    if (!bad) remember(name, files, @"");
    return bad;
}

static int layer_make(int i) {
    NSString *name = [NSString stringWithFormat:@"layer-%d", i], *calculator = @"/System/Applications/Calculator.app", *tool = in_cache([name stringByAppendingString:@".sh"]);
    NSMutableString *spec = [NSMutableString string];
    for (NSString *n in @[@"hello", @"uvm-window", @"uvm-draw", @"uvm-where", @"uvm-ahead", @"uvm-any", @"uvm-bar.dylib", @"uvm-remote"])
        if (!access(beside(n).fileSystemRepresentation, R_OK)) [spec appendFormat:@"file\t%@\t/bin/%@\t755\n", beside(n), n];
    [[NSString stringWithFormat:@"#!/bin/sh\necho layer %d\n", i] writeToFile:tool atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [spec appendFormat:@"file\t%@\t/bin/%@\t755\n", tool, name];
    if (i == 1) {
        if (keeps() && base_keeps_rules() && !access(rules().fileSystemRepresentation, R_OK)) [spec appendFormat:@"file\t%@\t/rules\t644\n", rules()];
        if ([NSFileManager.defaultManager fileExistsAtPath:calculator]) [spec appendFormat:@"tree\t%@\t/Calculator.app\tall\n", calculator];
        /* A small program of ours for iOS, to try in a session what such programs need. */
        NSDictionary *about = @{@"CFBundleIdentifier": @"io.github.0rg4n1z4t10n.macos-uvm.ios-hello", @"CFBundleName": @"Hello", @"CFBundleExecutable": @"Hello", @"CFBundlePackageType": @"APPL",
                                @"CFBundleShortVersionString": @"1", @"CFBundleVersion": @"1", @"MinimumOSVersion": @"17.0", @"CFBundleSupportedPlatforms": @[@"iPhoneOS"], @"UIDeviceFamily": @[@1, @2]};
        NSString *facts = in_cache(@"hello-info.plist");
        [[NSPropertyListSerialization dataWithPropertyList:about format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:facts atomically:YES];
        if (!access(beside(@"ios-hello").fileSystemRepresentation, R_OK)) [spec appendFormat:@"file\t%@\t/Hello.app/Hello\t755\nfile\t%@\t/Hello.app/Info.plist\t644\n", beside(@"ios-hello"), facts];
        printf("Calculator of this Mac: %d programs\n", trust_all(@[calculator, beside(@"ios-hello")], layer_path(i)));
    }
    unlink(in_cache([name stringByAppendingString:@".cdr"]).fileSystemRepresentation);
    return make_layer_image(name, [NSString stringWithFormat:@"{\"order\": %d, \"path\": [\"bin\"]}\n", i], spec, beside(@""));
}

static int boot(int argc, char **argv) {
    vm_options o = {.quiet = true, .sample_us = 500, .seconds = 20, .after_user_ms = 300, .shared_keys = true};
    variant v = {.cpus = 4, .mem = 4096, .check_us = 500};
    bool show = false;
    static struct option opts[] = {{"log", 0, 0, 'l'}, {"cpus", 1, 0, 'c'}, {"memory", 1, 0, 'm'}, {"seconds", 1, 0, 's'},
                                   {"check-us", 1, 0, 'u'}, {"args", 1, 0, 'a'}, {"after-ms", 1, 0, 'w'}, {"process-keys", 0, 0, 'p'},
                                   {"full-tree", 0, 0, 't'}, {"map-disk", 0, 0, 'd'}, {"map-kernel", 0, 0, 'k'}, {"command", 0, 0, 'x'},
                                   {"show", 0, 0, 'h'}, {"root", 1, 0, 'r'}, {"cold", 0, 0, 'z'}, {"network", 0, 0, 'n'}, {"layers", 1, 0, 'y'}, {"screen", 1, 0, 'g'}, {"card", 1, 0, 'C'}, {"check", 0, 0, 'q'}, {"keys", 0, 0, 'K'}, {0, 0, 0, 0}};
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
        case 'r': v.root = !strcmp(optarg, "disk") ? BASE_ON_DISK : !strcmp(optarg, "memory") ? BASE_IN_MEMORY : RESTORE_DISK; break;
        case 'z': v.cold = true; break;
        case 'n': v.net = true; break;
        case 'y': v.layers = atoi(optarg); break;
        case 'g': v.screen = optarg; break;
        case 'C': v.card = optarg; break;
        case 'q': v.check = true; break;
        case 'K': v.keys = true; break;
        default: return usage();
        }
    }
    if (optind != argc || v.cpus < 1 || v.cpus > 16 || v.mem < 1024 || v.mem > 65536) return usage();
    printf("set %s\n", describe(&v).UTF8String);
    if (show) return 0;
    if (v.card) setenv("UVM_GFX", v.card, 1);
    alarm((unsigned)o.seconds + 15);
    o.quiet = !v.log;
    o.shared_keys = !v.own_keys;
    o.sample_us = v.check_us;
    o.kernel_mapped = v.map_kernel;
    machine m;
    old_machine = old_kernel(in_cache(@"kernel.raw").fileSystemRepresentation);
    vm_defaults(&m, (uint64_t)v.mem, v.cpus);
    m.minimal_tree = !v.full_tree;
    char dir[NEW_FOLDER];
    NSString *words = v.log ? @"serial=3 -v wdt=-1 keepsyms=1" : @"serial=0", *fresh = nil;
    if (v.command) {
        if (!new_folder(dir)) return 1;
        o.vsock_dir = dir;
        o.commands = steps;
        o.ncommands = v.net ? COUNT(steps) : 1;
        static vm_command line;
        if (getenv("UVM_LINE")) line = (vm_command){"line", strdup([NSString stringWithFormat:@"{\"op\":\"exec\",\"argv\":[\"/bin/sh\",\"-c\",\"%s\"]}", getenv("UVM_LINE")].UTF8String), 25000, "line.out"}, o.commands = &line, o.ncommands = 1;
        for (NSString *d in [@(getenv("UVM_LAB_DISKS") ?: "") componentsSeparatedByString:@","]) if (d.length) device_disk(d.UTF8String, false);
        o.add_devices = devices_add;
        vm_pci(&m);
        words = [words stringByAppendingString:v.root == BASE_ON_DISK ? @" +base-disk" : v.root == BASE_IN_MEMORY ? @" +base" : @" +own"];
        words = [words stringByAppendingString:v.net ? @"" : @" uvm.net=0"];
        if (v.screen) {
            words = [words stringByAppendingString:@" +gfx uvm.launchd=1"];
            v.layers = 1;
            o.graphics = true;
            o.commands = window_steps;
            o.ncommands = COUNT(window_steps);
            sscanf(v.screen, "%dx%d", &o.width, &o.height);
            o.picture = in_cache(@"screen.png").fileSystemRepresentation;
            if (v.check) o.commands = check_steps, o.ncommands = COUNT(check_steps);
            check_steps[6].save = strdup(in_cache(@"guest-terminal.b64").fileSystemRepresentation);
            window_steps[5].save = strdup(in_cache(@"guest-window.b64").fileSystemRepresentation);
            window_steps[9].save = strdup(in_cache(@"guest-terminal.b64").fileSystemRepresentation);
        }
        words = v.layers ? [words stringByAppendingFormat:@" uvm.layers=%d", v.layers] : [words stringByAppendingString:@" uvm.disks=0"];
    }
    if (v.root && v.cold) {
        fresh = in_cache([NSString stringWithFormat:@"fresh-%d.img", getpid()]);
        if (clonefile(in_cache(@"base.img").fileSystemRepresentation, fresh.fileSystemRepresentation, 0)) return fprintf(stderr, "error: no copy of the base: %s\n", strerror(errno)), 1;
        use_base(fresh);
    }
    if (v.root == BASE_ON_DISK) device_disk(base_image().fileSystemRepresentation, true);
    for (int i = 1; i <= v.layers; i++)
        if (also_trust(layer_path(i)), device_disk(layer_path(i).fileSystemRepresentation, true)) return fprintf(stderr, "error: layer %d is missing\n", i), 1;
    if (v.net && device_network(dir, arc4random())) return fprintf(stderr, "error: the network can't start\n"), 1;
    NSString *args = [NSString stringWithFormat:@"%s %@ %s", BASE_ARGS, words, v.words ?: ""];
    uint8_t *ram;
    boot_layout l;
    make_room(&m, args.UTF8String);
    if (load(&m, args.UTF8String, 1 + arc4random_uniform(15), 0, v.map_disk, v.map_kernel, &ram, &l)) return 1;
    printf("stage loading_begins %.2f\nstage parts_open %.2f\nstage parts_placed %.2f\nstage placed_in_memory %.2f\n", load_ms[0] - process_start_ms, load_ms[1] - process_start_ms,
           load_ms[2] - process_start_ms, now_ms() - process_start_ms);
    vm_create(&m, ram);
    printf("stage vm_created %.2f\n", now_ms() - process_start_ms);
    int r = vm_boot(&m, ram, &l, &o);
    if (v.screen) picture_from(@"guest-window"), picture_from(@"guest-terminal");
    if (fresh) unlink(fresh.fileSystemRepresentation);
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

extern int old_swaps_taken;
static int place(const char *dir, int cpus, const char *extra) {
    machine m = plain_machine(cpus);
    m.minimal_tree = !strstr(extra, "+full");
    if (strstr(extra, "+pci")) m.ecam = 0x10000000, m.ecam_size = 0x10000000, m.pci_mem = 0x20000000, m.pci_mem_size = 0x8000000, m.msi_frame = 0x37000000;
    uint8_t *ram;
    boot_layout l;
    old_machine = old_kernel(in_cache(@"kernel.raw").fileSystemRepresentation);
    NSString *args = [NSString stringWithFormat:strncmp(extra, "serial=0", 8) ? @"%s serial=3 -v wdt=-1 keepsyms=1 %s" : @"%s %s", BASE_ARGS, extra];
    bool base = make_room(&m, args.UTF8String);
    if (strstr(extra, "+safari")) also_trust(in_cache(@"system.img"));
    if (load(&m, args.UTF8String, 3, strstr(extra, "+id") ? 0x123456789abcdef : 0, false, false, &ram, &l)) return 1;
    printf("records for new pictures lengthened: %d\n", old_swaps_taken);
    key_calls_change(ram, &l, true, true);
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
    for (NSString *d in strstr(extra, "+safari") ? SAFARI_DISKS : @[]) [j appendFormat:@"disk %@\n", in_cache(d)];
    if (base) [j appendFormat:@"memdisk %#llx %#x %@\n", l.ramdisk_pa, VOLUME_AT, in_cache(@"base.img")];
    for (int i = 0; i < 2 && strstr(extra, "+gfx"); i++)
        [j appendFormat:@"gfx%d %#llx\ngfx%d_len %#llx\ngfx%d_irq %#x\n", i, l.graphics[i].pa, i, l.graphics[i].len, i, l.graphics[i].irq];
    if (strstr(extra, "+display")) [j appendString:@"display 1\n"];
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
    if (l.variant_va) [j appendFormat:@"variant %#llx\n", l.variant_va - l.virt_base];
    printf("nonce slot wait %u ms at %#llx, root check at %#llx, halt at %#llx, kind of system at %#llx, check of signed pages at %#llx\n", l.sleep_ms, l.sleep_va, l.root_check_va, l.halt_va, l.variant_va, l.page_check_va);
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

static char *last_of(const void *at, char c, size_t n) {
    for (const char *p = (const char *)at + n; p > (const char *)at;) if (*--p == c) return (char *)p;
    return NULL;
}

/* Without the notes that Apple's frameworks repeat: "DATE TIME PROGRAM[..] [subject] text" shows three times at most for each text. */
static NSString *without_repeats(NSString *text) {
    static NSCountedSet *seen;
    if (!seen) seen = [NSCountedSet set];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSString *l in [text componentsSeparatedByString:@"\n"]) {
        NSRange program = [l rangeOfString:@"] ["];
        if (l.length > 30 && [l characterAtIndex:4] == '-' && [l characterAtIndex:10] == ' ' && program.length) {
            NSString *said = [[l substringFromIndex:program.location] stringByReplacingOccurrencesOfString:@"0x[0-9a-f]+" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, l.length - program.location)];
            [seen addObject:said];
            if ([seen countForObject:said] > 3) continue;
        }
        [kept addObject:l];
    }
    return [kept componentsJoinedByString:@"\n"];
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
    NSMutableString *s = [NSMutableString string];
    char buf[4096];
    for (ssize_t r; (r = read(fd[0], buf, sizeof buf)) > 0;) {
        [all appendBytes:buf length:(NSUInteger)r];
        char *end = last_of(all.bytes, '\n', all.length);
        if (!end) continue;
        NSUInteger whole = (NSUInteger)(end - (char *)all.bytes) + 1;
        NSData *lines = [all subdataWithRange:NSMakeRange(0, whole)];
        NSString *more = without_repeats([[NSString alloc] initWithData:lines encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:lines encoding:NSISOLatin1StringEncoding]);
        [all replaceBytesInRange:NSMakeRange(0, whole) withBytes:NULL length:0];
        [s appendString:more];
        if (show) printf("%s", more.UTF8String), fflush(stdout);
    }
    [s appendString:[[NSString alloc] initWithData:all encoding:NSISOLatin1StringEncoding]];
    close(fd[0]);
    waitpid(pid, status, 0);
    child = 0;
    dispatch_source_cancel(t);
    if (WIFEXITED(*status) && [args.firstObject isEqual:@"boot"] && ![args containsObject:@"--show"] && [s rangeOfString:@"stopped after"].location == NSNotFound) {
        [s appendFormat:@"error: ended early with status %d\n", WEXITSTATUS(*status)];
        if (show) printf("error: ended early with status %d\n", WEXITSTATUS(*status));
    }
    if (WIFSIGNALED(*status)) {
        NSString *how = [NSString stringWithFormat:@"ended by signal %d\n", WTERMSIG(*status)];
        if (show) printf("%s", how.UTF8String);
        [s appendString:how];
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
    {"with its log and every device of Apple's tree", 1, 4096, 500, .log = true, .full_tree = true, .command = true},
    {"with its log, from the base on a disk, with network", 1, 4096, 500, .log = true, .command = true, .root = BASE_ON_DISK, .net = true},
};

#define QUICK 4, 4096, 0, .map_disk = true, .map_kernel = true, .command = true
static const variant quiet[] = {
    {"as 0.0.6's best", QUICK},
    {"base on a disk", QUICK, .root = BASE_ON_DISK},
    {"base in memory", QUICK, .root = BASE_IN_MEMORY},
    {"base on a disk, read anew", QUICK, .root = BASE_ON_DISK, .cold = true},
    {"base in memory, read anew", QUICK, .root = BASE_IN_MEMORY, .cold = true},
    {"disk, one layer", QUICK, .root = BASE_ON_DISK, .layers = 1},
    {"disk, two layers", QUICK, .root = BASE_ON_DISK, .layers = 2},
    {"disk and network", QUICK, .root = BASE_ON_DISK, .net = true},
    {"memory and network", QUICK, .root = BASE_IN_MEMORY, .net = true},
    {"memory, protection, one key set", QUICK, .root = BASE_IN_MEMORY, .words = "+sip +sleep"},
    {"memory, keys per process", QUICK, .root = BASE_IN_MEMORY, .own_keys = true},
    {"memory, all protection on", QUICK, .root = BASE_IN_MEMORY, .own_keys = true, .words = "+sip +sleep"},
};

static const variant windows[] = {
    {"without a display", QUICK, .root = BASE_ON_DISK, .net = true, .screen = "none"},
    {"with a display", QUICK, .root = BASE_ON_DISK, .net = true, .screen = "1440x900"},
};

/* Each question of this build as a start of its own. */
#define PICTURES QUICK, .root = BASE_ON_DISK, .net = true, .screen = "1440x900", .check = true
static const variant checks[] = {
    {"pictures fetched 60 times a second", PICTURES, .card = "frames=1"},
};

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
    const struct { const variant *all; int n; } lists[] = {{logs, COUNT(logs)}, {quiet, COUNT(quiet)}, {windows, COUNT(windows)}, {checks, COUNT(checks)}};
    for (int k = 0, i = 0; k < COUNT(lists); i + 1 < lists[k].n ? i++ : (k++, i = 0)) {
        const variant *v = &lists[k].all[i];
        NSString *out = run_variant(v, @[@"--show"], 10, false);
        printf("%-44s %s", v->label, out.UTF8String);
        bad += [out containsString:@"error:"];
    }
    return bad != 0;
}

/* The lines that answer something, cut to a length that can be pasted. */
static NSString *short_form(NSString *out) {
    NSMutableString *s = [NSMutableString string];
    int crash = 0;
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        NSString *line = l;
        NSRange notes = [l rangeOfString:@"[renderer]"];
        if ([l hasSuffix:@", from:"]) crash = 16;
        if ([l hasPrefix:@"window_server_waits"] || [l hasPrefix:@"window_server_says"] || [l hasPrefix:@"title_bar"]) crash = 40;
        if (!l.length) crash = 0;
        bool keep = crash-- > 0 || notes.length || [l containsString:@": right, "] || [l containsString:@": WRONG, "];
        for (NSString *p in @[@"window_server took", @"first_command took", @"drawing took", @"drawing_again took", @"key_store took", @"key store",  @"terminal took", @"web_browser took", @"typed command", @"the guest's own picture", @"no picture", @"picture: ", @"error:",
                              @"stopped after", @"ended by", @"guest's panic", @"ended with", @"gfx: ", @"dyld["])
            keep |= [l hasPrefix:p];
        keep |= [l hasPrefix:@"log "] && ([l containsString:@"KeyStore"] || [l containsString:@"xART"] || [l containsString:@"XART"]);
        if (!keep) continue;
        if (notes.length) line = [@"Apple's framework: " stringByAppendingString:[l substringFromIndex:NSMaxRange(notes) + 1]];
        [s appendFormat:@"  %@\n", line.length > 170 ? [line substringToIndex:170] : line];
    }
    return s;
}

static int making = -1;
/* This version's files stay as long as this program runs, and nobody else makes any until use_made. */
static bool hold_files(void) {
    if (use_begin(in_cache(@"").fileSystemRepresentation)) return false;
    making = use_making(in_cache(@"").fileSystemRepresentation);
    return true;
}

static int check(void) {
    signal(SIGTERM, end_with_child);
    signal(SIGINT, end_with_child);
    printf("uvm-boot-test %s, drawing test\nhost %s, macOS %s (%s), power %s\n", VERSION, sysctl_text("machdep.cpu.brand_string").UTF8String, sysctl_text("kern.osproductversion").UTF8String,
           sysctl_text("kern.osversion").UTF8String, power().UTF8String);
    if (!hold_files() || fetch_all(nil) || prepare_kernel() || prepare(beside(@"uvm-init")) || base_prepare(beside(@"")) || make_layer(1)) return printf("stopped: the disks couldn't be made\n"), 1;
    use_made(making);
    NSMutableString *whole = [NSMutableString string];
    for (int i = 0; i < COUNT(checks); i++) {
        printf("\n%d. %s\n", i + 1, checks[i].label);
        NSString *out = run_variant(&checks[i], @[@"--seconds", checks[i].screen ? @"110" : @"30"], 130, false);
        printf("%s", short_form(out).UTF8String);
        [whole appendFormat:@"\n== %d. %s\n%@", i + 1, checks[i].label, out];
        [whole writeToFile:in_cache(@"check-whole.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    base_clean();
    printf("\nend of the drawing test. Save Whole Report has every line.\n");
    return 0;
}

/* One start through uvm-start as the uvm tool does it: the events, a command, then its end by the guest and by force. */
static void try_uvm_start(void) {
    char dir[NEW_FOLDER], socket[100], out[4096];
    if (!new_folder(dir)) return;
    snprintf(socket, sizeof socket, "%s/vsock", dir);
    for (int force = 0; force < 2; force++) {
        mkdir(socket, 0700);
        double t = now_ms();
        int listener = ask_listen(socket, 7071);
        NSTask *vm = [NSTask new];
        vm.executableURL = [NSURL fileURLWithPath:beside(@"uvm-start")];
        vm.arguments = @[base_image(), @(dir)];
        NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
        [env addEntriesFromDictionary:@{@"EVENTS_FD": @"1", @"END_WITH_PARENT": @"1", @"NET": @"1", @"SECONDS": @"120", @"DISKS": [layer_path(1) stringByAppendingString:@":ro"], @"MORE_BOOT_ARGS": @"uvm.layers=1"}];
        vm.environment = env;
        if (listener < 0 || ![vm launchAndReturnError:nil]) { printf("error: uvm-start didn't start\n"); break; }
        child = vm.processIdentifier;
        int status = ask_ready(listener, 60000) ? -1 : ask_run(socket, 3, 7070, steps[0].json, out, sizeof out, 10000);
        printf("first command after %.1f ms, status %d: %s", now_ms() - t, status, out);
        status = ask_run(socket, 3, 7070, "{\"op\":\"exec\",\"argv\":[\"layer-1\"]}", out, sizeof out, 10000);
        printf("the layer's command, status %d: %s", status, out);
        kill(vm.processIdentifier, force ? SIGQUIT : SIGTERM);
        for (int i = 0; i < 100 && vm.running; i++) usleep(100000);
        if (vm.running) printf("note it didn't end within 10 s\n"), kill(vm.processIdentifier, SIGKILL);
        [vm waitUntilExit];
        child = 0;
        close(listener);
        printf("ended %s with status %d\n", force ? "by force" : "by the guest", vm.terminationStatus);
    }
    printf("%s", [NSString stringWithContentsOfFile:[@(dir) stringByAppendingPathComponent:@"vmm.err"] encoding:NSUTF8StringEncoding error:nil].UTF8String ?: "");
    [NSFileManager.defaultManager removeItemAtPath:@(dir) error:nil];
}

/* The threads that do something or wait for something else than work. The first one always. */
static NSString *busy_threads(const char *text) {
    NSMutableString *s = [NSMutableString string];
    int n = 0;
    for (NSString *t in [@(text) componentsSeparatedByString:@"  thread "]) {
        bool idle = false;
        for (NSString *usual in @[@"CFRunLoopRun", @"mach_msg_server_once", @"server_threadEPv", @"kevent"]) idle |= [t containsString:usual];
        if (n++ > 1 && (idle || [t componentsSeparatedByString:@"\n"].count < 4)) continue;
        [s appendFormat:@"%@%@", n > 1 ? @"  thread " : @"", t];
    }
    return s;
}

/* The Dock names a program after the app folder that it's in, so each app of the guest gets a small one, with a copy of this program. */
NSString *folder_for(NSString *app) {
    /* It only shows windows, so it's signed without the right to run a VM. */
    NSString *plain = access(beside(@"uvm-windows").fileSystemRepresentation, R_OK) ? beside(@"uvm-start") : beside(@"uvm-windows");
    NSString *contents = [in_cache([app stringByAppendingString:@".app"]) stringByAppendingPathComponent:@"Contents"], *program = [contents stringByAppendingPathComponent:@"MacOS/uvm-start"];
    NSArray *files = @[plain, own_file(), program, [contents stringByAppendingPathComponent:@"Info.plist"]];
    if (as_before(app, files, @"")) return program;
    NSData *us = [NSData dataWithContentsOfFile:plain];
    NSString *ident = [app stringByReplacingOccurrencesOfString:@" " withString:@"-"];
    NSDictionary *info = @{@"CFBundleName": app, @"CFBundleDisplayName": app, @"CFBundleExecutable": @"uvm-start", @"CFBundlePackageType": @"APPL",
                           @"CFBundleIdentifier": [@"io.github.0rg4n1z4t10n.macos-uvm.guest." stringByAppendingString:ident], @"NSHighResolutionCapable": @YES};
    [NSFileManager.defaultManager createDirectoryAtPath:program.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
    if (!us || (![us isEqual:[NSData dataWithContentsOfFile:program]] && ![us writeToFile:program atomically:YES]) || chmod(program.fileSystemRepresentation, 0755)) return beside(@"uvm-start");
    if (run_tool(@[program, @"--here"], NULL)) return printf("note macOS doesn't start a program in %s.app, so the Dock shows another name\n", app.UTF8String), beside(@"uvm-start");
    remember(app, files, @"");
    return program;
}

/* An app in a VM, each of its windows a window of this Mac. The VM ends with it, when no window opens, and on Stop. Then
 * the report gets what the guest was doing. */
static char app_socket[100];
static atomic_bool window_seen;

static int in_guest(const char *json, char *out, unsigned size, int wait_ms) { return ask_run(app_socket, 3, 7070, json, out, size, wait_ms); }

static NSString *shell_line(const char *line) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:@{@"op": @"exec", @"argv": @[@"/bin/sh", @"-c", @(line)]} options:0 error:nil] encoding:NSUTF8StringEncoding];
}

/* What the first start of each app leaves on this Mac, so that later ones are faster (docs/apple-silicon/kept.md). Neither is a state of the VM, and a VM never
 * changes a kept file. UVM_KEEP=0 keeps and uses neither.
 * "graphics": Metal's own files with compiled graphics programs (com.apple.metal). macOS in the VM would compile them at each start, and apps wait for that.
 * "ahead": which parts of macOS's files such a start had read. uvm-ahead asks for them early, beside launchd, which else waits for the disk page by page. */
/* "own-1" and "own-2": the settings that the app itself has written 4 s after its first and its second start. Without them each start in a VM is the app's very first, and some do much more then.
 * They are taken only if nobody has clicked, typed or chosen anything in that VM yet, so nothing of a person's is in them. Of the apps tried only Terminal gains, so this is off unless
 * UVM_KEEP_SETTINGS=1. An app's sandbox isn't kept: Safari's has more than tar can read back. */
#define OWN_FOLDER "/private/var/root/Library/Preferences"
#define UNTOUCHED "test ! -e /private/tmp/uvm-touched"
#define OWN_FILES UNTOUCHED " && cd " OWN_FOLDER " && tar -cf - . && " UNTOUCHED
#define THESE_FILES(more_files, more) "cd /; { find private/var/folders -type d; find private/var/folders -type f \\( -path '*/com.apple.metal/*' -o -path '*/com.apple.LaunchServices.dv/*'" more_files " \\); " more \
    "} 2> /dev/null > /private/tmp/graphics-list; tar -n -cf - -T /private/tmp/graphics-list; rm /private/tmp/graphics-list"
#define GRAPHICS_FILES THESE_FILES("", "")
/* With them, what macOS itself keeps of an app's translated sandbox rules: in the app's container, which is otherwise empty, and WebKit's. */
#define GRAPHICS_AND_RULES THESE_FILES(" -o -name CompiledSandbox", "find private/var/root/Library/Containers -type d -o -type l -o -name .com.apple.containermanagerd.metadata.plist; ")
static bool keeps(void) { return strcmp(getenv("UVM_KEEP") ?: "1", "0") && strcmp(getenv("UVM_VMM_SECURE") ?: "0", "1"); }

static bool old_waits(void) { return getenv("UVM_ONE_BY_ONE") != NULL; }

static NSString *kept(const char *what, const char *app, const char *how) {
    /* A full system in recovery's place has other users, other apps and its own list of them. */
    bool apart = getenv("UVM_SYSTEM") && strcmp(what, "rules");
    NSString *made_for = [NSString stringWithFormat:@"%d %s%s %@ %@", base_keeps_rules() ? 4 : 3, apart ? "full " : "", how, sysctl_text("kern.osversion"), [NSString stringWithContentsOfFile:in_cache(@"base-recipe.txt") encoding:NSUTF8StringEncoding error:nil]];
    uint64_t sum = 14695981039346656037ull;
    for (const char *c = made_for.UTF8String; *c; c++) sum = (sum ^ (uint8_t)*c) * 1099511628211ull;
    return in_cache([NSString stringWithFormat:@"kept/%s-%s-%016llx", what, app, sum]);
}

static NSString *settings_of(const char *app, int start) { return kept(start == 1 ? "own-1" : "own-2", app, ""); }
static bool keeps_settings(void) { return keeps() && !old_waits() && !strcmp(getenv("UVM_KEEP_SETTINGS") ?: "0", "1"); }
static bool settled(const char *app) { return !keeps_settings() || !access(settings_of(app, 2).fileSystemRepresentation, F_OK); }

/* An app that never started here has no files of its own yet, so its first start takes those of the app that was kept last: most of what they hold is the same for all apps. */
static NSString *own_or_last(NSString *file) {
    NSArray *part = [file.lastPathComponent componentsSeparatedByString:@"-"];
    NSString *best = file, *begin = [part.firstObject stringByAppendingString:@"-"], *end = [@"-" stringByAppendingString:part.lastObject];
    struct stat s;
    time_t newest = 0;
    if (!access(file.fileSystemRepresentation, F_OK)) return file;
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:in_cache(@"kept") error:nil]) {
        NSString *path = in_cache([@"kept/" stringByAppendingString:n]);
        if ([n hasPrefix:begin] && [n hasSuffix:end] && !stat(path.fileSystemRepresentation, &s) && s.st_mtime > newest) newest = s.st_mtime, best = path;
    }
    return best;
}

/* COMMAND has a %lu for the file's size. */
static void give_kept(NSString *file, const char *command) {
    NSData *d = [NSData dataWithContentsOfFile:file];
    char *piece = calloc(1, 4096), kind, line[512];
    double from = now_ms();
    snprintf(line, sizeof line, command, (unsigned long)d.length);
    int fd = d.length ? ask_open(app_socket, 3, 7070, shell_line(line).UTF8String) : -1;
    for (NSUInteger at = 0; fd >= 0 && at < d.length; at += 32768) {
        NSUInteger left = d.length - at;
        if (ask_send(fd, (const char *)d.bytes + at, (unsigned)MIN(32768, left))) break;
    }
    NSMutableString *said = [NSMutableString string];
    while (fd >= 0 && ask_next(fd, &kind, piece, 4096) >= 0 && kind != ASK_EXIT) [said appendString:@(piece) ?: @""];
    if (fd >= 0) close(fd), printf("the VM has %s, %lu KB, after %.0f ms. %s\n", file.lastPathComponent.UTF8String, (unsigned long)d.length >> 10, now_ms() - from, said.UTF8String);
    if (fd >= 0 && [file.lastPathComponent hasPrefix:@"graphics-"] && base_keeps_rules())
        printf("%s %s that app's own sandbox rules from an earlier start\n", file.lastPathComponent.UTF8String, memmem(d.bytes, d.length, "CompiledSandbox", 15) ? "has" : "lacks");
    free(piece);
}

/* What COMMAND prints in the VM, into FILE. The command's status, or -1. */
static int save_to(NSString *file, const char *command) {
    char *piece = malloc(1 << 20), kind = 0, *told;
    int status = -1;
    [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    int fd = ask_open(app_socket, 3, 7070, shell_line(command).UTF8String);
    FILE *to = fd < 0 ? NULL : fopen(file.fileSystemRepresentation, "w");
    for (int n; to && (n = ask_next(fd, &kind, piece, 1 << 20)) >= 0 && kind != ASK_EXIT;) if (kind == ASK_STDOUT) fwrite(piece, 1, (size_t)n, to);
    if (kind == ASK_EXIT && (told = strstr(piece, "\"status\":"))) status = atoi(told + 9);
    if (fd >= 0) close(fd);
    if (to && fclose(to)) status = -1;
    free(piece);
    return status;
}

static void take_kept(NSString *file, const char *command) {
    if (!access(file.fileSystemRepresentation, F_OK)) return;
    NSString *fresh = [file stringByAppendingFormat:@".%d", getpid()];
    bool whole = !save_to(fresh, command) && !rename(fresh.fileSystemRepresentation, file.fileSystemRepresentation);
    if (!whole) unlink(fresh.fileSystemRepresentation);
    printf("%s %s for the next starts\n", file.lastPathComponent.UTF8String, whole ? "is kept" : "couldn't be kept");
}

/* What macOS's services had to translate in this start because no earlier one had. The VM's next disk of ours has it. */
static int take_rules(void *unused) {
    (void)unused;
    NSString *fresh = [rules() stringByAppendingFormat:@".%d", getpid()];
    int bad = save_to(fresh, TAKE_RULES("/private/tmp/uvm-rules", "/private/tmp/uvm-touched"));
    if (!bad) {
        NSData *old = [NSData dataWithContentsOfFile:rules()], *new = [NSData dataWithContentsOfFile:fresh];
        blob all = rules_add((blob){(uint8_t *)old.bytes, old.length}, (blob){(uint8_t *)new.bytes, new.length});
        if (!all.data) bad = TAKE_NOTHING;
        else if ([[NSData dataWithBytesNoCopy:all.data length:all.len] writeToFile:rules() atomically:YES]) printf("sandbox rules kept: %zu KB\n", all.len >> 10);
        else bad = -1;
    }
    unlink(fresh.fileSystemRepresentation);
    static bool said;
    if (!said && (!bad || bad == TAKE_NOTHING)) said = true, printf("macOS's services %s sandbox rules that earlier starts had kept\n", bad ? "needed only" : "needed more than the");
    if (bad == TAKE_TOUCHED) printf("somebody uses the VM now, so no more sandbox rules are kept from this start\n");
    else if (bad > 0 && bad != TAKE_NOTHING) printf("the new sandbox rules couldn't be kept: %d\n", bad);
    return bad;
}

static void end_app(const char *why, bool details) {
    static atomic_flag begun = ATOMIC_FLAG_INIT;
    static char out[1 << 17];
    if (atomic_flag_test_and_set(&begun)) return;
    printf("%s\n", why);
    const vm_command last[] = {{"what the app printed", SHELL("cut -c1-400 /private/tmp/s | head -c 90000"), 3000},
                               {"where the app's main thread was in its first seconds", SHELL("i=0; until [ -s /private/tmp/first-seconds ] || [ $i = 30 ]; do sleep 0.1; i=$((i + 1)); done; head -c 120000 /private/tmp/first-seconds"), 8000},
                               {"when each program in the VM started", SHELL(BIN "uvm-where --when | sort -n"), 5000},
                               {"launchd before its first service", SHELL("grep -E 'boot.task|bootstrap mode|hello, launchd' /private/var/log/com.apple.xpc.launchd/launchd.log 2> /dev/null | grep -v Skipping | cut -c12-120"), 3000},
                               {"picture", PICTURE, 5000}, {"where the app was", APP_WAITS, 5000}, {"what the window server said", SERVER_SAYS, 5000}, {"processes", STUCK, 15000}, {"journal", JOURNAL, 3000}};
    for (int i = 0; i < (details ? COUNT(last) : 7); i++) {
        in_guest(last[i].json, out, sizeof out, last[i].wait_ms);
        printf("== %s\n%s\n", last[i].stage, i == 5 ? busy_threads(out).UTF8String : out);
        if (i == 4 && !in_guest(PICTURE_FILE, out, sizeof out, 3000)) {
            [@(out) writeToFile:in_cache(@"guest-app.b64") atomically:YES encoding:NSUTF8StringEncoding error:nil];
            picture_from(@"guest-app");
        }
        fflush(stdout);
    }
    if (child > 0) kill(child, SIGQUIT);
}

static const struct { const char *name, *title, *json; } apps[] = {
    {"terminal", "Terminal", SHELL(TO_FILE("( " OPEN("Terminal") " )", "/private/tmp/s") "true")},
    {"disk-utility", "Disk Utility", SHELL(TO_FILE("( " OPEN("Disk*Utility") " )", "/private/tmp/s") "true")},
    {"startup-disk", "Startup Disk", SHELL(TO_FILE("( " OPEN("Startup*Disk") " )", "/private/tmp/s") "true")},
    {"repair-assistant", "RepairAssistant", SHELL(TO_FILE("( " OPEN("RepairAssistant") " )", "/private/tmp/s") "true")},
    {"calculator", "Calculator", SHELL(TO_FILE("( " OPEN("Calculator") " )", "/private/tmp/s") "true")},
    {"web-browser", "Web Browser", SHELL(TO_FILE("( " OPEN(BROWSER) " )", "/private/tmp/s") "true")},
    {"safari", "Safari", SHELL(TO_FILE("( " SAFARI " )", "/private/tmp/s") "true")},
};

/* For the comparison: a start with the waits that boot test 0.0.32 still had. */

/* The program that will show the app starts first, so that the Dock has it, bouncing, while the VM gets ready. macOS takes 65 ms to start it, which nothing here waits for. */
static NSString *first_app(NSString *title) {
    NSString *program = folder_for(title), *app = program.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    NSString *path = [NSTemporaryDirectory() stringByAppendingFormat:@"uvm-%d-first", getpid()];
    if (![app.pathExtension isEqual:@"app"] || !windows_possible()) return nil;
    NSString *us = [NSString stringWithFormat:@"%d", getpid()];
    NSArray *by_macos = @[@"/usr/bin/open", @"-n", app, @"--args", @"--app", path, us];
    if (old_waits()) return run_tool(by_macos, NULL) ? nil : path;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ if (run_tool(by_macos, NULL)) run_tool(@[program, @"--app", path, us], NULL); });
    return path;
}

/* The whole way from the click to the picture, with no gap: each step ends where the next one begins. */
static struct { char name[72]; double end; } took[24];
static int steps_done;
static void done_at(const char *name, double end) {
    double from = steps_done ? took[steps_done - 1].end : click_ms();
    if (steps_done < COUNT(took)) snprintf(took[steps_done].name, sizeof took[0].name, "%s", name), took[steps_done++].end = end;
    printf("%s: %.0f ms\n", name, end - from);
}
static void done_with(const char *name) { done_at(name, wall_ms()); }

static void sum_up(const char *title) {
    double app = getenv("UVM_APP_START") ? strtod(getenv("UVM_APP_START"), NULL) : 0, end = steps_done ? took[steps_done - 1].end : click_ms();
    printf("== %s, step by step\n", title);
    for (int i = 0; i < steps_done; i++) printf("%7.0f ms  %s\n", took[i].end - (i ? took[i - 1].end : click_ms()), took[i].name);
    printf("%7.0f ms  TOTAL, from your click to the first real picture on this Mac\n", end - click_ms());
    if (app) printf("%7.0f ms  from the start of macOS Boot Test itself, which waited %.0f ms for that click\n", end - app, click_ms() - app);
}

/* When the first real picture was on the Mac, as uvm-start wrote it down. */
static double picture_time(const char *dir, int seconds) {
    NSString *file = [@(dir) stringByAppendingPathComponent:@"first-picture"];
    for (int i = 0; i < seconds * 50; i++, usleep(20000)) {
        double at = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil].doubleValue;
        if (at > 0) return at;
    }
    return 0;
}

/* A line of shell in the guest whose vsock folder is DIR, for experiments. With GUEST_INPUT=1 it gets this program's input. */
static int guest_line(const char *dir, const char *line) {
    static char piece[1 << 20];
    char kind;
    int fd = ask_open(dir, 3, 7070, shell_line(line).UTF8String), status = 1;
    if (fd < 0) return fprintf(stderr, "no guest at %s\n", dir), 75;
    if (getenv("GUEST_INPUT")) dispatch_async(dispatch_get_global_queue(0, 0), ^{
        static char in[32768];
        for (ssize_t n; (n = read(0, in, sizeof in)) > 0 && !ask_send(fd, in, (unsigned)n);) {}
        ask_send(fd, in, 0);
    });
    for (int n; (n = ask_next(fd, &kind, piece, sizeof piece)) >= 0;) {
        const char *s = kind == ASK_EXIT ? strstr(piece, "\"status\"") : NULL;
        if (s && (s = strchr(s, ':'))) status = atoi(s + 1);
        if (kind == ASK_EXIT) break;
        fwrite(piece, 1, (size_t)n, kind == ASK_STDERR ? stderr : stdout);
    }
    return status;
}

#define AS_RECOVERY "export __OSINSTALL_ENVIRONMENT=1 HOME=/var/root OS_ACTIVITY_DT_MODE=enable UVM_LOOK=1; cd /; "
/* Recovery's whole screen, with two of its programs. Apple's own start page (Recovery Springboard) asks Apple first whether the Mac is activated, which a VM can't answer, and we leave that check alone. */
#define WHOLE SHELL(TO_FILE("( " AS_RECOVERY "cd /System/Applications/Utilities; for a in \\\"Disk Utility\\\" Terminal; do [ -d \\\"$a.app\\\" ] && { " BIN "uvm-where --run \\\"$PWD/$a.app/Contents/MacOS/$a\\\" & sleep 1; }; done; wait )", "/private/tmp/s") "true")

static int start_app(const char *name, const char *title, const char *start, bool full, bool screens, bool whole);

static int open_app(const char *name) {
    for (int i = 0; i < COUNT(apps); i++)
        /* Calculator needs libraries that recovery lacks and Safari's disks bring. */
        if (!strcmp(apps[i].name, name)) return start_app(name, apps[i].title, apps[i].json, !strcmp(name, "safari") || !strcmp(name, "calculator"), false, false);
    if (!strcmp(name, "whole")) return start_app(name, "macOS Recovery", WHOLE, false, false, true);
    if (strncmp(name, "app:/", 5)) return usage();
    /* The path of any app of this recovery. What is kept of its starts goes by its name, as for those above. */
    NSString *path = @(name + 4), *is = path.lastPathComponent.stringByDeletingPathExtension, *place = screens_place(path);
    NSString *key = [path hasPrefix:@"/Applications/Safari"] ? @"web-browser" : [is.lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@"-"];
    if (![path.pathExtension isEqual:@"app"] || [path rangeOfString:@"'"].length || [path rangeOfString:@"/../"].length) return usage();
    NSString *line = [NSString stringWithFormat:@TO_FILE("( " AS_RECOVERY "a='%@'; [ -d \"$a\" ] || { echo not in this system; exit 9; }; " BIN "uvm-where --run \"$(ls -d \"$a\"/Contents/MacOS/* | head -1)\" )", "/private/tmp/s") "true", place ?: path];
    return start_app(strdup(key.UTF8String), strdup(is.UTF8String), strdup(shell_line(line.UTF8String).UTF8String), false, place != nil, false);
}

/* All that a start of this version's recovery needs. */
static int make_all(bool steps) {
    say_drivers();
    if (fetch_all(nil)) return -1;
    if (steps) done_with("Apple's parts are here");
    if (prepare_kernel()) return -1;
    if (steps) done_with("the kernel's file");
    if (base_prepare(beside(@""))) return -1;
    if (steps) done_with("the base disk");
    if (make_layer(1)) return -1;
    if (steps) done_with("the disk with our programs and Calculator");
    return 0;
}

static int say_apps(void) {
    NSArray *all = base_apps(beside(@""));
    for (NSArray *a in all) printf("app\t%s\n", [a componentsJoinedByString:@"\t"].UTF8String);
    return all.count ? 0 : 1;
}

static int get_version(void) {
    if (!hold_files()) return 1;
    int bad = make_all(false) || screens_prepare(beside(@"")) || say_apps();
    use_made(making);
    base_clean();
    printf(bad ? "stopped: this version isn't ready\n" : "ready\n");
    return bad;
}

/* Deletes one version's files, unless a VM or an experiment uses them. The first version's folder also holds the others and the session's, and that of a macOS 11 the one for its starts with graphics drivers. */
static int delete_folder(NSString *at) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSArray *others = @[@"lab", @"other-macos", @"full-macos"], *stay = @[];
    if (!getenv("UVM_MACOS")) stay = [others arrayByAddingObjectsFromArray:@[@"lab-log.txt", @"vm-running", @"disk-short"]];
    if (access(at.fileSystemRepresentation, F_OK)) return 0;
    if ([files fileExistsAtPath:[at stringByAppendingPathComponent:@"graphics"]]) stay = [stay arrayByAddingObject:@"graphics"];
    for (NSString *f in others) if (![stay containsObject:f] && [files fileExistsAtPath:[at stringByAppendingPathComponent:f]]) return printf("error: this folder also holds other versions, so nothing was deleted\n"), 1;
    if (!use_none(at.fileSystemRepresentation)) return printf("error: a VM uses this version's files, so they stay\n"), 1;
    NSArray *all = [files contentsOfDirectoryAtPath:at error:nil];
    const char *big[256];
    int n = 0;
    for (NSString *f in all) if ([@[@"img", @"dmg", @"raw", @"aea", @"part"] containsObject:f.pathExtension] && n < COUNT(big)) big[n++] = strdup([at stringByAppendingPathComponent:f].fileSystemRepresentation);
    if (use_open(big, n)) return printf("error: a program still uses this version's files, so they stay\n"), 1;
    for (NSString *f in all)
        if (![stay containsObject:f] && ![f hasPrefix:@".in-use"] && ![files removeItemAtPath:[at stringByAppendingPathComponent:f] error:nil]) return printf("error: %s couldn't be deleted\n", f.UTF8String), 1;
    if (!stay.count) [files removeItemAtPath:at error:nil];
    return 0;
}
/* With ALL a macOS 11 goes with and without its graphics drivers, else only what this setting starts. */
static int delete_version(bool all) {
    NSString *at = cache_dir(), *beside = nil;
    if (all && !getenv("UVM_CACHE") && getenv("UVM_MACOS")) beside = [at.lastPathComponent isEqual:@"graphics"] ? at.stringByDeletingLastPathComponent : [at stringByAppendingPathComponent:@"graphics"];
    if ([at.lastPathComponent isEqual:@"graphics"] || !beside ? delete_folder(at) || (beside && delete_folder(beside)) : delete_folder(beside) || delete_folder(at)) return 1;
    return printf("deleted\n"), 0;
}

static int start_app(const char *name, const char *title, const char *start, bool full, bool screens, bool whole) {
    char dir[NEW_FOLDER], out[4096];
    signal(SIGTERM, end_with_child);
    signal(SIGINT, end_with_child);
    signal(SIGPIPE, SIG_IGN);
    if (!hold_files()) return 1;
    bool tests = getenv("UVM_TESTS") != NULL;
    NSString *waits = whole || tests || access(in_cache(@"kernel-placed.raw").fileSystemRepresentation, R_OK) ? nil : first_app(@(title));
    done_with("a program for the app's windows");
    bool stopped = make_all(true);
    if (full && !stopped) stopped = safari_prepare(beside(@"")), done_with("the disks with the full system's libraries");
    if (screens && !stopped) stopped = screens_prepare(beside(@"")), done_with("the disk with recovery's own screens");
    use_made(making);
    if (stopped) return printf("stopped: the disks couldn't be made\n"), 1;
    if (!waits && !whole && !tests) waits = first_app(@(title)), done_with("a program for the app's windows, after the download");
    if (!new_folder(dir)) return 1;
    snprintf(app_socket, sizeof app_socket, "%s/vsock", dir);
    mkdir(app_socket, 0700);
    const char *vm_dir = strdup(dir);
    double t = now_ms();
    const char *card = getenv("UVM_GFX") ?: CARD;
    NSString *graphics = kept("graphics", name, card), *ahead = kept("ahead", name, "");
    int listener = ask_listen(app_socket, 7071);
    NSString *disks = [layer_path(1) stringByAppendingString:@":ro"];
    NSArray *more = full ? SAFARI_DISKS : screens ? @[@"recovery-screens.img"] : @[];
    for (NSString *d in more) disks = [disks stringByAppendingFormat:@",%@:ro", in_cache(d)];
    if (getenv("UVM_LAB_DISKS")) disks = [disks stringByAppendingFormat:@",%s", getenv("UVM_LAB_DISKS")];
    NSTask *vm = [NSTask new];
    vm.executableURL = [NSURL fileURLWithPath:beside(@"uvm-start")];
    vm.arguments = @[base_image(), @(dir)];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    [env addEntriesFromDictionary:@{@"EVENTS_FD": @"1", @"END_WITH_PARENT": @"1", @"NET": @"1", @"SECONDS": @(getenv("UVM_SECONDS") ?: "1200"), @"DISKS": disks, @"MORE_BOOT_ARGS": [NSString stringWithFormat:@"uvm.layers=%d uvm.tasks=%d %s", 1 + (int)more.count, atoi(getenv("UVM_TASKS") ?: strcmp(getenv("UVM_VMM_SECURE") ?: "0", "1") ? "15" : "0"), getenv("UVM_BOOT_ARGS") ?: ""],
                                    @"WINDOWS": getenv("UVM_WINDOWS") ? @(getenv("UVM_WINDOWS")) : @BIN "uvm-where --later " BIN "uvm-window", @"PICTURE": [@(dir) stringByAppendingPathComponent:@"screen.png"]}];
    env[@"UVM_GFX"] = @(card);
    if (keeps()) {
        env[@"UVM_SHADERS"] = in_cache(@"kept/this-mac");
        [NSFileManager.defaultManager createDirectoryAtPath:env[@"UVM_SHADERS"] withIntermediateDirectories:YES attributes:nil error:nil];
    }
    env[@"UVM_STAMP"] = @"1";
    env[@"UVM_CLICK"] = [NSString stringWithFormat:@"%.3f", click_ms()];
    if (waits) env[@"UVM_FIRST"] = waits;
    if (whole) env[@"UVM_WHOLE"] = @"always";
    vm.environment = env;
    if (listener < 0 || ![vm launchAndReturnError:nil]) return printf("error: uvm-start didn't start\n"), 1;
    child = vm.processIdentifier;
    int status = 1;
    bool silent = true;
    for (int i = 0; i < 120 && silent && vm.running; i++) silent = ask_ready(listener, 500);
    if (silent) {
        printf(vm.running ? "error: the guest's agent didn't answer\n" : "error: the VM ended before its start was through\n");
        if (vm.running) kill(child, SIGQUIT);
    } else {
        done_with("the VM's start up to our agent's first answer");
        if (tests) printf("tests: vm %.0f %s\n", now_ms() - t, dir);
        int starts_before = settled(name) ? 2 : !access(settings_of(name, 1).fileSystemRepresentation, F_OK);
        if (keeps_settings() && starts_before)
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ give_kept(settings_of(name, starts_before), "mkdir -p " OWN_FOLDER " && cd " OWN_FOLDER " && head -c %lu | tar -xpf -"); });
        if (keeps()) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ give_kept(own_or_last(ahead), BIN "uvm-ahead read %lu"); });
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ give_kept(own_or_last(graphics), old_waits() ? "cd / && head -c %lu | tar -xpP --exclude '*LaunchServices*' -f -" : "cd / && head -c %lu | tar -xpPf -"); });
        }
        if (getenv("UVM_EARLY")) dispatch_async(dispatch_get_global_queue(0, 0), ^{ static char said[8192]; int n = ask_run(app_socket, 3, 7070, shell_line(getenv("UVM_EARLY")).UTF8String, said, sizeof said, 20000); printf("early: %d %s\n", n, said); });
        signal(SIGTERM, SIG_IGN);
        dispatch_source_t stop = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_global_queue(0, 0));
        dispatch_source_set_event_handler(stop, ^{ end_app("stopped by hand", !atomic_load(&window_seen)); });
        dispatch_resume(stop);
        if (!getenv("UVM_LOOK")) start = [@(start) stringByReplacingOccurrencesOfString:@" UVM_LOOK=1" withString:@""].UTF8String;
        if (getenv("UVM_START")) start = shell_line(getenv("UVM_START")).UTF8String;
        bool first_others = full || not_as_recovery() || old_waits();
        if (first_others) {
            NSString *mark = [@(vm_dir) stringByAppendingPathComponent:@"windows-ready"];
            while (now_ms() - t < 30000 && access(mark.fileSystemRepresentation, F_OK)) usleep(1000);
            if (getenv("UVM_SYSTEM")) kill(child, SIGUSR2);
            else if (not_as_recovery()) printf("the containers' keeper: status %d\n%s\n", in_guest(KEEPER, out, sizeof out, 10000), out), kill(child, SIGUSR2);
            if (full && in_guest(NO_SOUND, out, sizeof out, 10000)) printf("the sound server is still there: %s\n", out);
        }
        /* The app starts by itself once the window server answers. Before launchd is there, the agent says 75. */
        start = strdup([@(start) stringByReplacingOccurrencesOfString:@"\"-c\",\"" withString:@"\"-c\",\"" BIN "uvm-where --with com.apple.windowserver.active || exit $?; "].UTF8String);
        int before;
        while ((before = in_guest(start, out, sizeof out, 40000)) == 75 && vm.running && now_ms() - t < 30000) usleep(1000);
        if (before) printf("the app couldn't be started: %d %s\n", before, out);
        done_with("launchd and the window server, up to the app's start");
        if (tests) printf("tests: screen %.0f\n", before ? 0 : now_ms() - t);
        if (!tests) dispatch_async(dispatch_get_global_queue(0, 0), ^{
            char first[4096];
            /* With a user's session of its own the window server tells its windows only to a program in it. */
            const char *wait = getenv("UVM_SESSION_WAIT");
            int none = in_guest(wait ? shell_line(wait).UTF8String : SHELL(BIN "uvm-window --wait 60"), first, sizeof first, 70000);
            if (!none) {
                atomic_store(&window_seen, true);
                done_with("the app opens its first window in the VM");
                printf("first window: %s", first);
                double at = picture_time(vm_dir, 60);
                if (!at) printf("no real picture of it came to this Mac within 60 s\n");
                else done_at("its first real picture is on this Mac", at), sum_up(name);
                bool new_app = at && keeps() && (access(ahead.fileSystemRepresentation, F_OK) || access(graphics.fileSystemRepresentation, F_OK)), new_settings = at && starts_before < 2;
                dispatch_group_t others = dispatch_group_create();
                if (at && keeps() && base_keeps_rules() && !getenv("UVM_SYSTEM")) dispatch_group_async(others, dispatch_get_global_queue(0, 0), ^{ take_in_turns(take_rules, NULL, new_app || !getenv("UVM_ONCE"), sleep); });
                if (new_app) take_kept(ahead, BIN "uvm-ahead list");
                if (new_app || new_settings) sleep(4);
                if (new_app) take_kept(graphics, base_keeps_rules() ? GRAPHICS_AND_RULES : GRAPHICS_FILES);
                dispatch_group_wait(others, DISPATCH_TIME_FOREVER);
                if (new_settings) take_kept(settings_of(name, starts_before + 1), OWN_FILES);
                if (getenv("UVM_ONCE") && getenv("UVM_LOOK")) sleep(5), end_app("this start was only looked at", false);
                else if (getenv("UVM_ONCE") && child > 0) kill(child, SIGQUIT);
            } else if (printf("no window: %d %s\n", none, first), none > 0 && whole) printf("no window opened yet. The whole screen stays until you press Stop\n");
            else if (none > 0) end_app(none == 1 ? "no window opened within 60 s, so this ends by itself" : "the window server went away, so this ends by itself", true);
        });
        if (!tests) dispatch_async(dispatch_get_global_queue(0, 0), ^{
            static char said[1 << 17];
            const int at[] = {10, 35};
            for (int i = 0; i < COUNT(at); i++) {
                sleep(at[i] - (i ? at[i - 1] : 0));
                if (!i && !in_guest(SHELL(BIN "uvm-where --texts /System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight ebirth; " BIN "uvm-draw look"), said, sizeof said, 10000)) printf("== texts and look\n%s\n", said);
                if (!in_guest(APP_WAITS, said, sizeof said, 10000)) printf("== where the app is, %d s after the window server started\n%s\n", at[i], busy_threads(said).UTF8String);
                if (!in_guest(SERVER_WAITS, said, sizeof said, 10000)) printf("== where the window server is\n%s\n", busy_threads(said).UTF8String);
                if (!in_guest(SERVER_NEWS, said, sizeof said, 5000) && strlen(said) > 2) printf("== what it said up to then\n%s\n", said);
            }
        });
        while ((whole || tests) && vm.running) sleep(1);
        while (vm.running && in_guest(SHELL("tail -1 /private/tmp/s | grep -q '^ended with' && exit 7"), out, sizeof out, 5000) != 7) sleep(1);
        if (vm.running) end_app("the app ended", !atomic_load(&window_seen));
        status = !tests && !atomic_load(&window_seen);
    }
    [vm waitUntilExit];
    child = 0;
    rename([@(dir) stringByAppendingPathComponent:@"screen.png"].fileSystemRepresentation, in_cache(@"screen.png").fileSystemRepresentation);
    printf("== what uvm-start said meanwhile. Apple's lines without a time have that of the line before\n");
    char head[STAMP_LENGTH + 1];
    stamp(head, wall_ms());
    for (NSString *l in [without_repeats([NSString stringWithContentsOfFile:[@(dir) stringByAppendingPathComponent:@"vmm.err"] encoding:NSUTF8StringEncoding error:nil] ?: @"") componentsSeparatedByString:@"\n"])
        if (has_stamp(l.UTF8String)) memcpy(head, l.UTF8String, STAMP_LENGTH), printf("%s\n", l.UTF8String);
        else if (l.length) printf("%s%s\n", head, l.UTF8String);
    base_clean();
    return status;
}

/* Ways to start an app, taken in turns so that a slow moment of the Mac meets all of them. */
static const struct { const char *name, *card, *keep, *list, *tasks, *calls, *before; } ways[] = {{"as boot test 0.0.30 did it, but for its base disk", CARD_APART, "0", "apple", "0", "all", "1"}, {"as it is now", CARD, "1", "short", "15", "needed", NULL},
    {"now, but the card in Apple's own process", CARD_APART, "1", "short", "15", "needed", NULL}, {"as boot test 0.0.32 did it, but for its base disk", CARD_LEVEL_1, "1", "short", "7", "needed", "1"}};
enum { WAY_NOW = 1 };
static atomic_bool enough;
static void stop_comparing(int s) { (void)s, atomic_store(&enough, true); if (child > 0) kill(child, SIGTERM); }

static NSString *one_start(const char *name, int way, bool look) {
    NSTask *t = [NSTask new];
    NSPipe *p = [NSPipe pipe];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    [env removeObjectForKey:@"UVM_APP_START"];
    env[@"UVM_ONCE"] = @"1", env[@"UVM_GFX"] = @(ways[way].card), env[@"UVM_KEEP"] = @(ways[way].keep), env[@"DRIVER_LIST"] = @(ways[way].list), env[@"UVM_TASKS"] = @(ways[way].tasks), env[@"KEY_CALLS"] = @(ways[way].calls), env[@"UVM_CLICK"] = [NSString stringWithFormat:@"%.3f", wall_ms()];
    env[@"UVM_ONE_BY_ONE"] = ways[way].before ? @(ways[way].before) : nil;
    if (ways[way].before) env[@"PAGE_CHECKS"] = @"on", env[@"MEMORY_AHEAD"] = @"0";
    if (look) env[@"UVM_LOOK"] = @"1";
    t.executableURL = [NSURL fileURLWithPath:own_file()];
    t.arguments = @[@"open", @(name)];
    t.environment = env;
    t.standardOutput = t.standardError = p;
    if (atomic_load(&enough) || ![t launchAndReturnError:nil]) return nil;
    child = t.processIdentifier;
    dispatch_source_t late = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0));
    dispatch_source_set_timer(late, dispatch_time(DISPATCH_TIME_NOW, (look ? 90 : 40) * (int64_t)NSEC_PER_SEC), DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(late, ^{ [t terminate]; });
    dispatch_resume(late);
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    dispatch_source_cancel(late);
    child = 0;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
}

/* Its steps by name, in milliseconds. */
static NSDictionary<NSString *, NSNumber *> *steps_of(NSString *said, NSMutableArray<NSString *> *order) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSUInteger from = [said rangeOfString:@", step by step\n"].location;
    if (from == NSNotFound) return d;
    for (NSString *l in [[said substringFromIndex:from] componentsSeparatedByString:@"\n"]) {
        const char *c = l.UTF8String, *ms;
        if (has_stamp(c)) c += STAMP_LENGTH;
        double v = strtod(c, NULL);
        if (!(ms = strstr(c, " ms  ")) || strspn(c, " 0123456789") != (size_t)(ms - c) + 1) continue;
        NSString *n = !strncmp(ms + 5, "TOTAL", 5) ? @"TOTAL" : @(ms + 5);
        d[n] = @(v);
        if (![order containsObject:n]) [order addObject:n];
    }
    return d;
}

static int by_size(const void *a, const void *b) { return (*(const double *)a > *(const double *)b) - (*(const double *)a < *(const double *)b); }

static int compare(const char *name) {
    enum { ROUNDS = 6 }; /* the first one isn't counted: it reads the disks anew */
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *seen[COUNT(ways)];
    signal(SIGTERM, stop_comparing), signal(SIGINT, stop_comparing), signal(SIGPIPE, SIG_IGN);
    printf("uvm-boot-test %s: %s, started %d times in %d ways, in turns. Its window comes and goes meanwhile\n%s, macOS %s, power %s\n", VERSION, name, ROUNDS * COUNT(ways), COUNT(ways),
           sysctl_text("machdep.cpu.brand_string").UTF8String, sysctl_text("kern.osproductversion").UTF8String, power().UTF8String);
    for (int w = 0; w < COUNT(ways); w++) seen[w] = [NSMutableArray array];
    for (int i = 0; i < COUNT(apps); i++)
        for (int k = 0; !strcmp(apps[i].name, name) && k < 2 && !settled(name) && !atomic_load(&enough); k++)
            printf("the app's own settings after its start number %d are kept first\n", k + 1), fflush(stdout), one_start(name, WAY_NOW, false);
    for (int r = 0; r < ROUNDS && !atomic_load(&enough); r++)
        for (int k = 0; k < COUNT(ways) && !atomic_load(&enough); k++) {
            int w = (k + r) % COUNT(ways);
            NSString *said = one_start(name, w, false);
            NSDictionary *steps = steps_of(said, order);
            printf("%d. %-44s %s\n", r + 1, ways[w].name, steps[@"TOTAL"] ? [NSString stringWithFormat:@"%.0f ms", [steps[@"TOTAL"] doubleValue]].UTF8String : "no picture");
            if (!steps[@"TOTAL"] && !atomic_load(&enough)) printf("== what it said\n%s\n", [said substringFromIndex:said.length > 6000 ? said.length - 6000 : 0].UTF8String);
            if (r && steps[@"TOTAL"]) [seen[w] addObject:steps];
            fflush(stdout);
        }
    printf("== from the click to the first real picture on this Mac, in ms, without the first round\n%-3s%-46s%7s%8s%9s%8s\n", "", "", "median", "lowest", "highest", "starts");
    for (int w = 0; w < COUNT(ways); w++) {
        double v[ROUNDS];
        int c = 0;
        for (NSDictionary *d in seen[w]) v[c++] = [d[@"TOTAL"] doubleValue];
        qsort(v, (size_t)c, sizeof *v, by_size);
        if (c) printf("%c  %-46s%7.0f%8.0f%9.0f%8d\n", 'A' + w, ways[w].name, c % 2 ? v[c / 2] : (v[c / 2 - 1] + v[c / 2]) / 2, v[0], v[c - 1], c);
        else printf("%c  %-46s no start showed a picture\n", 'A' + w, ways[w].name);
    }
    printf("== where the time goes: the median of each step, in ms\n%-66s", "");
    for (int w = 0; w < COUNT(ways); w++) printf(" %5c", 'A' + w);
    printf("\n");
    for (NSString *n in order) {
        printf("%-66.66s", n.UTF8String);
        for (int w = 0; w < COUNT(ways); w++) {
            double v[ROUNDS];
            int c = 0;
            for (NSDictionary *d in seen[w]) if (d[n]) v[c++] = [d[n] doubleValue];
            qsort(v, (size_t)c, sizeof *v, by_size);
            if (c) printf(" %5.0f", c % 2 ? v[c / 2] : (v[c / 2 - 1] + v[c / 2]) / 2);
            else printf("     -");
        }
        printf("\n");
    }
    if (!atomic_load(&enough)) printf("\n== one more start, %s, that is looked at closely, which takes time of its own\n%s\n", ways[WAY_NOW].name, one_start(name, WAY_NOW, true).UTF8String);
    return 0;
}

#ifndef PREVIEW
/* What a remote session can start the VM with. "echo NAME > /private/tmp/next" in the guest picks one. */
/* The session's starts of the VM. not_recovery: 1 changes what programs hear about the system right away, 2 once the containers' keeper runs, more after so many seconds. The inside asks for one by its name and can't change anything in it. */
static const struct { const char *name, *card, *args; int not_recovery; bool whole; } remote_starts[] = {
    {"usual", CARD, "", 0, false},
    {"card-apart", CARD_APART, "", 0, false},
    {"level-2", "frames=1,deviceFeatureLevel=2", "", 0, false},
    {"key-storage", CARD, " +key-storage", 0, false},
    {"no-restore", CARD, " +no-restore", 0, false},
    {"full", CARD, "", 0, false},
    {"full-not-recovery", CARD, "", 1, false},
    {"full-not-recovery-kept", CARD, "", 2, false},
    {"full-not-recovery-late", CARD, "", 60, false},
    {"not-recovery", CARD, "", 1, false},
    {"not-recovery-kept", CARD, "", 2, false},
    {"not-recovery-late", CARD, "", 60, false},
    {"whole", CARD, "", 0, true},
    {"full-whole", CARD, "", 0, true},
    {"full-card-apart", CARD_APART, "", 0, false},
    {"full-key-storage", CARD, " +key-storage", 0, false},
    {"full-tso", CARD, "", 0, false},
};

/* Puts a file of this program's own making into the guest. */
static void put_in_guest(NSString *file, const char *name) {
    NSData *d = [NSData dataWithContentsOfFile:file];
    static char piece[4096];
    char kind;
    if (!d.length) return;
    int fd = ask_open(app_socket, 3, 7070, [NSString stringWithFormat:@SHELL("mkdir -p /private/tmp/shown; head -c %lu > /private/tmp/shown/%s"), (unsigned long)d.length, name].UTF8String);
    if (fd < 0) return;
    for (NSUInteger at = 0; at < d.length; at += 32768) {
        NSUInteger left = d.length - at;
        if (ask_send(fd, (const char *)d.bytes + at, (unsigned)MIN(32768, left))) break;
    }
    while (ask_next(fd, &kind, piece, sizeof piece) >= 0 && kind != ASK_EXIT) {}
    close(fd);
}

/* The pictures come from the program that shows the windows, out of its own layers. */
static void show_windows(NSString *dir) {
    char out[64];
    NSString *done = [dir stringByAppendingPathComponent:@"shown.done"];
    for (int i = 0; i < SHOWN_MOST; i++) unlink([dir stringByAppendingFormat:@"/shown-%d.png", i].fileSystemRepresentation);
    unlink(done.fileSystemRepresentation);
    kill(child, SIGUSR1);
    for (int i = 0; i < 50 && access(done.fileSystemRepresentation, F_OK); i++) usleep(100000);
    in_guest(SHELL("rm -rf /private/tmp/shown"), out, sizeof out, 5000);
    for (int i = 0; i < SHOWN_MOST; i++) put_in_guest([dir stringByAppendingFormat:@"/shown-%d.png", i], [NSString stringWithFormat:@"%d.png", i].UTF8String);
    put_in_guest([dir stringByAppendingPathComponent:@"shown.txt"], "all.txt");
}

/* Why the VM ended, for the next one: the lines about that and the kernel's last words, which say nothing about this Mac. */
static void keep_last_words(const char *dir) {
    static const char *const about[] = {"stopped after", "note ", "cpu ", "exits "};
    NSMutableString *kept = [NSMutableString string];
    bool panic = false;
    NSString *all = [NSString stringWithContentsOfFile:[@(dir) stringByAppendingPathComponent:@"vmm.err"] encoding:NSUTF8StringEncoding error:nil];
    for (NSString *l in [all componentsSeparatedByString:@"\n"]) {
        if ([l hasPrefix:@"guest's panic text"]) panic = true;
        if ([l hasPrefix:@"exits "]) panic = false;
        bool one = panic;
        for (int i = 0; i < COUNT(about); i++) one |= [l hasPrefix:@(about[i])];
        if (one) [kept appendFormat:@"%@\n", l];
    }
    [kept writeToFile:in_cache(@"last-words.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static int remote_session(NSString *key, bool night) {
    char dir[NEW_FOLDER], out[4096];
    const char *names[COUNT(remote_starts)];
    /* By the clock on the wall, so that a Mac that slept doesn't keep it open for longer. */
    time_t end = time(NULL) + (night ? 12 : 2) * 3600;
    for (int i = 0; i < COUNT(remote_starts); i++) names[i] = remote_starts[i].name;
    signal(SIGINT, end_with_child);
    signal(SIGPIPE, SIG_IGN);
    if (!remote_name()) return printf("error: set the tunnel up first\n"), 1;
    if (!hold_files() || fetch_all(nil) || prepare_kernel() || base_prepare(beside(@"")) || make_layer(1)) return printf("stopped: the disks couldn't be made\n"), 1;
    /* The disks of Safari and Calculator, if they were made before. */
    bool all_disks = !access(in_cache(@"safari.img").fileSystemRepresentation, R_OK) && !safari_prepare(beside(@""));
    /* Parts of this Mac's macOS are of another version than the VM's: its App Store asks the VM's libraries for functions that they no longer have. */
    unlink(in_cache(@"host.img").fileSystemRepresentation);
    bool rosetta_disk = night && all_disks && !rosetta_parts(beside(@""));
    use_made(making);
    static atomic_bool stopping;
    signal(SIGTERM, SIG_IGN);
    dispatch_source_t stop = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_global_queue(0, 0));
    dispatch_source_set_event_handler(stop, ^{
        atomic_store(&stopping, true);
        remote_close();
        if (child > 0) kill(child, SIGQUIT);
    });
    dispatch_resume(stop);
    pid_t awake = 0;
    if (night) {
        /* Keeps the Mac from sleeping while it has power, not the display, and ends with this program. */
        char me[16], *argv[] = {"/usr/bin/caffeinate", "-s", "-w", me, NULL};
        extern char **environ;
        snprintf(me, sizeof me, "%d", getpid());
        if (posix_spawn(&awake, argv[0], NULL, NULL, argv, environ)) awake = 0, printf("the Mac may go to sleep, since caffeinate didn't start\n");
    }
    allowance starts = {10, 300, 0, 0}, pictures = {2, 3000, 0, 0};
    bool open = false;
    int quick = 0;
    for (int start = 0; start >= 0 && !atomic_load(&stopping) && time(NULL) < end;) {
        if (!new_folder(dir)) break;
        snprintf(app_socket, sizeof app_socket, "%s/vsock", dir);
        mkdir(app_socket, 0700);
        bool full = all_disks && !strncmp(remote_starts[start].name, "full", 4);
        NSString *disks = [layer_path(1) stringByAppendingString:@":ro"];
        for (NSString *d in full ? SAFARI_DISKS : @[]) disks = [disks stringByAppendingFormat:@",%@:ro", in_cache(d)];
        if (full && rosetta_disk) disks = [disks stringByAppendingFormat:@",%@:ro", in_cache(@"rosetta.img")];
        int ready = ask_listen(app_socket, 7071);
        NSTask *vm = [NSTask new];
        vm.executableURL = [NSURL fileURLWithPath:beside(@"uvm-start")];
        vm.arguments = @[base_image(), @(dir)];
        NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
        [env addEntriesFromDictionary:@{@"EVENTS_FD": @"1", @"END_WITH_PARENT": @"1", @"SECONDS": [NSString stringWithFormat:@"%ld", (long)(end - time(NULL)) + 1], @"DISKS": disks, @"UVM_GFX": @(remote_starts[start].card),
                                        @"MORE_BOOT_ARGS": [[NSString stringWithFormat:@"uvm.layers=%d", full ? 1 + (int)SAFARI_DISKS.count + rosetta_disk : 1] stringByAppendingString:@(remote_starts[start].args)], @"WINDOWS": @BIN "uvm-where --later " BIN "uvm-window"}];
        [env removeObjectForKey:@"NET"];
        [env removeObjectForKey:@"UVM_WHOLE"];
        env[@"UVM_TSO"] = strcmp(remote_starts[start].name, "full-tso") ? nil : @"1";
        env[@"UVM_CLIPBOARD"] = @"0";
        if (remote_starts[start].whole) env[@"UVM_WHOLE"] = @"1";
        vm.environment = env;
        printf("the VM starts, \"%s\", without a network\n", remote_starts[start].name);
        double since = now_ms();
        if (ready < 0 || ![vm launchAndReturnError:nil]) { printf("error: uvm-start didn't start\n"); break; }
        child = vm.processIdentifier;
        bool answered = !ask_ready(ready, 40000);
        close(ready);
        if (!answered && start) {
            printf("the guest didn't answer within 40 s, so the VM starts the usual way again\n");
            kill(child, SIGQUIT);
            [vm waitUntilExit];
            start = 0;
            continue;
        }
        while (vm.running && !atomic_load(&stopping) && in_guest(SERVER_RUNS, out, sizeof out, 5000) && now_ms() - since < 60000) usleep(50000);
        int change = remote_starts[start].not_recovery;
        if (change == 2) in_guest(KEEPER, out, sizeof out, 10000);
        if (change == 1 || change == 2) kill(child, SIGUSR2), change = 0;
        if (open) bridge_vm(app_socket);
        else if (remote_open(app_socket, key)) kill(child, SIGQUIT);
        else open = true;
        put_in_guest(in_cache(@"last-words.txt"), "last-words.txt");
        if (night && !rosetta_disk) put_in_guest(in_cache(@"rosetta-error.txt"), "rosetta-error.txt");
        int next = WISH_NONE;
        while (vm.running && next < 0 && time(NULL) < end) {
            sleep(1);
            out[0] = 0;
            if (change && now_ms() - since > change * 1000.0) kill(child, SIGUSR2), change = 0;
            if (getppid() == 1) atomic_store(&stopping, true);
            if (atomic_load(&stopping)) break;
            if (in_guest(SHELL("cd /private/tmp && [ -f next ] && head -c 99 next && rm -f next"), out, sizeof out, 5000)) continue;
            next = wish(out, names, COUNT(remote_starts));
            if (next == WISH_NONE) continue;
            if (next == WISH_REFUSED || !may(next == WISH_PICTURE ? &pictures : &starts, now_ms() / 1000)) {
                printf("the VM asked for something that it can't have, or too often\n");
                in_guest(SHELL("echo refused > /private/tmp/answer"), out, sizeof out, 5000);
                next = WISH_NONE;
            } else if (next == WISH_PICTURE) {
                printf("the VM gets pictures of its own windows\n");
                show_windows(@(dir));
            }
        }
        bool by_itself = !vm.running;
        if (vm.running) kill(child, SIGQUIT);
        [vm waitUntilExit];
        child = 0;
        if (by_itself) keep_last_words(dir);
        if (by_itself && night && open && !atomic_load(&stopping)) {
            int wait = comes_back_after((now_ms() - since) / 1000, &quick);
            if (wait < 0) printf("the VM ended by itself too often, so this ends\n");
            else printf("the VM ended by itself and comes back in %d s\n", wait);
            for (int i = 0; i < wait && !atomic_load(&stopping); i++) sleep(1);
            next = wait < 0 ? WISH_NONE : 0;
        }
        start = next;
    }
    if (time(NULL) >= end) printf("the session's time is up\n");
    remote_close();
    if (awake > 0) kill(awake, SIGTERM);
    rosetta_clean();
    base_clean();
    return 0;
}
#endif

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
    if (!hold_files() || fetch_all(nil)) {
        printf("stopped: the parts couldn't be downloaded\n");
        return 1;
    }
    NSString *ours = [[self_path() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"uvm-init"];
    if (prepare_kernel() || prepare(ours) || base_prepare(beside(@"")) || make_layer(1) || make_layer(2)) {
        printf("stopped: the disks couldn't be made\nend of report\n");
        return 1;
    }
    use_made(making);
    double limit = now_ms() + 10 * 60 * 1000;
    for (int i = 0; i < COUNT(logs); i++) {
        printf("\n== 3%c. A start %s\n", 'a' + i, logs[i].label);
        run_variant(&logs[i], @[@"--seconds", @"60", @"--after-ms", @"1000"], 85, true);
    }
    printf("\n== 4. Quiet starts. All times in ms from the start of our tool\n");
    printf("%-29s %9s %9s %9s %9s %9s %9s\n", "", "placed", "kernel", "agent", "command", "web", "https");
    for (int i = 0; i < COUNT(quiet) && now_ms() < limit; i++) {
        NSString *out = @"";
        for (int k = 0; k < 5 && now_ms() < limit; k++) {
            out = run_variant(&quiet[i], @[], 90, false);
            printf("%-26s #%d", quiet[i].label, k + 1);
            for (NSString *s in @[@"placed_in_memory", @"kernel_entered", @"agent_ready", @"first_command", @"first_web_answer", @"https_answer"]) {
                double t = stage(out, s);
                if (t < 0) printf(" %9s", "-"); else printf(" %9.1f", t);
            }
            printf("\n%s", trouble(out).UTF8String);
            if (stage(out, quiet[i].net ? @"first_web_answer" : @"first_command") >= 0) continue;
            printf("%s", out.UTF8String);
            break;
        }
        if (i == 1 || quiet[i].net) printf("-- detail of the last one\n%s--\n", out.UTF8String);
    }
    printf("\n== 5. The command that uvm will call\n");
    fflush(stdout);
    try_uvm_start();
    for (int i = 0; i < COUNT(windows) && now_ms() < limit; i++) {
        printf("\n== 6%c. Apple's window server, a window of our own, Terminal, Disk Utility and Web Browser, %s\n", 'a' + i, windows[i].label);
        run_variant(&windows[i], @[@"--seconds", @"120"], 150, true);
    }
    if (now_ms() >= limit) printf("stopped: the time for this report is up\n");
    base_clean();
    printf("pictures of the guest's screen, as this Mac and as the guest see it: screen.png, guest-window.jpg and guest-terminal.jpg in %s\n", cache_dir().UTF8String);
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
    double line_one = wall_ms();
    bool stamps = getenv("UVM_STAMP") != NULL;
    if (stamps) stamp_output(), unsetenv("UVM_STAMP");
    @autoreleasepool {
#ifdef __arm64__
        if (!strcmp(strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0], "uvm-start")) return start_vm(argc, argv);
#endif
        if (argc < 2) return usage();
        NSString *cmd = @(argv[1]);
        if (getenv("UVM_MACOS") && !other_macos(getenv("UVM_MACOS"))) return usage();
#ifdef __arm64__
        /* Apple's graphics framework tells what it refuses only in the system's log, which this copies to stderr. */
        if ([cmd isEqual:@"report"] || [cmd isEqual:@"open"] || [cmd isEqual:@"check"]) setenv("OS_ACTIVITY_DT_MODE", "enable", 1);
        if ([cmd isEqual:@"report"]) return report();
        if ([cmd isEqual:@"check"]) return check();
#ifndef PREVIEW
        if (([cmd isEqual:@"remote"] || [cmd isEqual:@"remote-night"]) && argc > 2) return remote_session(@(argv[2]), [cmd isEqual:@"remote-night"]);
#ifdef LAB
        if ([cmd isEqual:@"lab"] && argc > 3) return lab_session(@(argv[2]), atoi(argv[3]), argc > 4 && !strcmp(argv[4], "windows"), argc > 5 ? argv[5] : "");
        if ([cmd isEqual:@"lab-guard"] && argc > 3) return lab_guard(argv[2], argv[3]);
        if ([cmd isEqual:@"lab-canary"]) return lab_canary();
#endif
        if ([cmd isEqual:@"tunnel-set-up"] && argc > 2) return remote_set_up(@(argv[2])) ? 1 : 0;
        if ([cmd isEqual:@"tunnel-remove"]) return remote_remove() ? 1 : 0;
#endif
        if ([cmd isEqual:@"open"] && argc > 2) {
            if (argc > 3 && !other_macos(argv[3])) return usage();
            done_at("macOS lets the helper program run", line_one);
            return open_app(argv[2]);
        }
        if ([cmd isEqual:@"quick"] && argc == 3) {
            done_at("macOS lets the helper program run", line_one);
            NSString *title = @(argv[2]).lastPathComponent.stringByDeletingPathExtension, *name = [@"quick-" stringByAppendingString:[title.lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@"-"]];
            if (quick_ready(getenv("UVM_FIRST_FOLDER") ? @(getenv("UVM_FIRST_FOLDER")) : cache_dir(), @(argv[2]))) return printf("stopped: the disks couldn't be made\n"), 1;
            done_with("the copies of the disks");
            int bad = start_app(name.UTF8String, title.UTF8String, "", false, false, false);
            quick_over();
            return bad;
        }
        if ([cmd isEqual:@"full"] && argc >= 4 && full_known(@(argv[3]))) {
            NSString *first = getenv("UVM_FIRST_FOLDER") ? @(getenv("UVM_FIRST_FOLDER")) : cache_dir();
            if (![@(argv[3]) isEqual:@"27.3.1"]) setenv("UVM_MACOS", argv[3], 1);
            if (!strcmp(argv[2], "parts")) return full_parts(@(argv[3]), first);
            if (!strcmp(argv[2], "get")) return full_make(@(argv[3]), first);
            if (!strcmp(argv[2], "open")) return full_open(@(argv[3]), first, argc > 4 ? @(argv[4]) : nil);
            if (!strcmp(argv[2], "run") && argc == 5) return full_run(@(argv[3]), first, @(argv[4]));
            if (!strcmp(argv[2], "trial")) return full_trial(@(argv[3]), first, argc > 4 && atoi(argv[4]) > 0 ? atoi(argv[4]) : 5);
            if (!strcmp(argv[2], "delete")) return full_delete(@(argv[3]), first);
        }
        const bool all = argc == 4 && [cmd isEqual:@"delete"] && !strcmp(argv[3], "all");
        if (([cmd isEqual:@"get"] || [cmd isEqual:@"apps"] || [cmd isEqual:@"delete"]) && (argc == 3 || all)) {
            if (!other_macos(argv[2])) return usage();
            return [cmd isEqual:@"get"] ? get_version() : [cmd isEqual:@"delete"] ? delete_version(all) : say_apps();
        }
        if ([cmd isEqual:@"tests"] && argc > 3) {
            NSMutableArray *words = [NSMutableArray array];
            for (int i = 3; i < argc; i++) [words addObject:@(argv[i])];
            const bool fresh = [words.firstObject isEqual:@"--new"], on = [words.firstObject isEqual:@"--go-on"];
            if (fresh || on) [words removeObjectAtIndex:0];
            NSArray *parts = tests_parts(words);
            if (!parts) return 2;
            if (![@(argv[2]) isEqual:@"plan"]) return tests_run(@(argv[2]), parts, fresh);
            for (NSString *p in parts) printf("%s\n", p.UTF8String);
            return tests_plan(parts), 0;
        }
        if ([cmd isEqual:@"tests-report"] && argc == 3) return tests_report(@(argv[2]));
        if ([cmd isEqual:@"guest"] && argc > 3) return guest_line(argv[2], argv[3]);
        if ([cmd isEqual:@"compare"] && argc > 2) return compare(argv[2]);
        if ([cmd isEqual:@"plan"]) return plan();
        if ([cmd isEqual:@"probe"]) { alarm(20); return probe_run(); }
        if ([cmd isEqual:@"boot"]) return boot(argc - 1, argv + 1);
#endif
        if ([cmd isEqual:@"fetch"]) return fetch_all(argc > 2 ? @(argv[2]) : nil) ? 1 : 0;
        if ([cmd isEqual:@"prepare-base"] && argc > 2) return base_prepare(@(argv[2])) ? 1 : 0;
        if ([cmd isEqual:@"prepare-safari"] && argc > 2) return safari_prepare(@(argv[2])) ? 1 : 0;
        if ([cmd isEqual:@"fetch-base"]) return fetch_base() ? 1 : 0;
        if ([cmd isEqual:@"fetch-part"] && argc > 3) return fetch_part(@(argv[2]), @(argv[3])) ? 1 : 0;
        if ([cmd isEqual:@"fetch-large"] && argc > 3) return fetch_large(@(argv[2]), @(argv[3])) ? 1 : 0;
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
        if ([cmd isEqual:@"clean"]) base_clean();
        if ([cmd isEqual:@"clean"]) return [NSFileManager.defaultManager removeItemAtPath:cache_dir() error:nil] ? 0 : 1;
        return usage();
    }
}

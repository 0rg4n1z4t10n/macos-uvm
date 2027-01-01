#import "full.h"
#import "../src/releases.h"
#import "../src/base.h"
#include "../src/ask.h"
#include "../src/use.h"
#import "../old/fetch/old.h"
#include "disk.h"
#include "words.h"
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/clonefile.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

#define GROUP "7C1E1F0A-2731-4C91-9A00-5E5D1A5A0001"
#define SNAPSHOT "com.apple.os.update-0123456789ABCDEF"
#define ROOM_GB 40 /* the made disk, of which only what is written takes room */
#define KEEP_FREE (16ull << 30)

/* What a version's kernel needs beyond the usual (full/README.md). A changed word counts only for that build. */
typedef struct { NSString *version, *build, *words; bool libraries, ticket_hash, kernel_text, one_app, old; } full_release;
static const full_release RELEASES[] = {
    {@"27.3.1", @"26C91", nil, true, false, false, true},
    {@"26.6.2", @"25G83", nil, true, false, false},
    {@"15.6.1", @"24G90", nil, true, false, false},
    {@"14.6.1", @"23G93", nil, true, false, false},
    {@"12.6.1", @"21G217", @"0xfffffe0007cd421c:1400004b,0xfffffe00081e79cc:aa1f03e1,0xfffffe00081e79d0:97ed2ff8,0xfffffe00081e79ec:92800001", false, false, true},
};
static const full_release *release_of(NSString *v) {
    for (size_t i = 0; i < sizeof RELEASES / sizeof *RELEASES; i++) if ([v isEqual:RELEASES[i].version]) return &RELEASES[i];
    NSDictionary *r = release_named(v);
    if (!r || release_unopened(r, true)) return NULL;
    static full_release other;
    const int major = release_major(r).intValue;
    other = (full_release){release_name(r), r[@"build"], nil, major > 11, major > 11 && major < 15, false, false, major == 11};
    return &other;
}
bool full_known(NSString *v) { return release_of(v); }
NSString *full_folder(NSString *first, NSString *v) { return [[first stringByAppendingPathComponent:@"full-macos"] stringByAppendingPathComponent:v]; }

static NSString *const inside = @
#include "full-inside.inc"
;

static const full_release *now;
static NSString *first_folder, *folder;
static NSString *at(NSString *name) { return [folder stringByAppendingPathComponent:name]; }
static bool there(NSString *name) { struct stat s; return !stat(at(name).fileSystemRepresentation, &s) && s.st_size > 0; }
static void drop(NSString *name) { unlink(at(name).fileSystemRepresentation); }
static bool keep(NSString *name, const void *bytes, size_t n) { return [[NSData dataWithBytes:bytes length:n] writeToFile:at(name) atomically:YES]; }
static int wrong(NSString *what) { return printf("error: %s\n", what.UTF8String), fflush(stdout), -1; }
static void step(NSString *what) { printf("step %s\n", what.UTF8String), fflush(stdout); }

/* Where GB would do, a download is kept until its disk is there, so that a stopped try goes on after it. With less, at least LEAST, it's given back piece by piece, and a stopped try downloads it again. */
static bool tight;
static bool room_for(double gb, double least, NSString *what) {
    struct statfs s;
    const char *own = getenv("UVM_KEEP_GB");
    if (statfs(folder.fileSystemRepresentation, &s)) return true;
    const double stays = own ? atof(own) * 1e9 : getenv("UVM_LAB") ? 0 : KEEP_FREE, here = (double)s.f_bavail * s.f_bsize - stays;
    tight = here < gb * 1e9 || getenv("UVM_TIGHT");
    return here >= least * 1e9 || (wrong([NSString stringWithFormat:@"%@ needs %.0f GB more for a while, and %.0f GB stay free: %.1f GB are missing", what, least, stays / 1e9, least - here / 1e9]), false);
}

/* Apple's own tool opens a download. It reads it from us, so we know what it's done with. */
static int opened(NSString *from, NSString *to, NSString *key) {
    NSTask *t = [NSTask new];
    NSPipe *p = [NSPipe pipe];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/aea"], t.arguments = @[@"decrypt", @"-o", to, @"-key-value", key], t.standardInput = p;
    int in = open(from.fileSystemRepresentation, tight ? O_RDWR : O_RDONLY), out = p.fileHandleForWriting.fileDescriptor;
    if (in < 0 || ![t launchAndReturnError:nil]) return -1;
    [p.fileHandleForReading closeFile];
    enum { PIECE = 1 << 22 };
    char *b = malloc(PIECE);
    ssize_t n;
    uint64_t done = 0, gone = 0;
    bool bad = !b;
    while (!bad && (n = read(in, b, PIECE)) > 0) {
        for (ssize_t o = 0, w; !bad && o < n; o += w) if ((w = write(out, b + o, (size_t)(n - o))) <= 0) bad = true;
        done += (uint64_t)n;
        if (tight && done - gone >= 1 << 28) file_forget(in, gone, done), gone = done;
    }
    free(b), close(in);
    [p.fileHandleForWriting closeFile];
    [t waitUntilExit];
    return bad || n < 0 ? -1 : t.terminationStatus;
}

static NSDictionary *surroundings(NSDictionary *more) {
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    for (NSString *n in @[@"UVM_MACOS", @"UVM_CACHE", @"UVM_STAMP"]) [env removeObjectForKey:n];
    [env addEntriesFromDictionary:more];
    return env;
}

static pid_t vm_pid, child;

/* A program to its end, whose output goes to the log, or into the file TO. */
static int run(NSArray<NSString *> *args, NSDictionary *more, NSString *to) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:args[0]];
    t.arguments = [args subarrayWithRange:(NSRange){1, args.count - 1}];
    t.environment = surroundings(more);
    if (to) [NSFileManager.defaultManager createFileAtPath:to contents:nil attributes:nil], t.standardOutput = [NSFileHandle fileHandleForWritingAtPath:to];
    if (![t launchAndReturnError:nil]) return -1;
    child = t.processIdentifier;
    [t waitUntilExit];
    child = 0;
    return t.terminationStatus;
}

/* The VM at work: one at a time. */
static NSTask *vm;
static char vm_dir[NEW_FOLDER], vsock[100];
static const char *left[2]; /* a start's copies of the disks */
static void end_by_signal(int s) {
    if (vm_pid > 0) kill(vm_pid, SIGKILL);
    if (child > 0) kill(child, SIGTERM);
    for (int i = 0; i < 2; i++) if (left[i]) unlink(left[i]);
    _exit(128 + s);
}

static bool vm_start(NSString *image, NSDictionary *settings, int wait_ms) {
    if (!new_folder(vm_dir)) return false;
    snprintf(vsock, sizeof vsock, "%s/vsock", vm_dir);
    mkdir(vsock, 0700);
    if (there(@"system-id")) {
        NSString *id = [@(vm_dir) stringByAppendingPathComponent:@"system-id"];
        [[NSData dataWithContentsOfFile:at(@"system-id")] writeToFile:id atomically:YES];
        chmod(id.fileSystemRepresentation, 0600);
    }
    int listener = ask_listen(vsock, 7071);
    vm = [NSTask new];
    vm.executableURL = [NSURL fileURLWithPath:beside(@"uvm-start")];
    vm.arguments = @[image, @(vm_dir)];
    NSMutableDictionary *env = [surroundings(@{@"EVENTS_FD": @"1", @"END_WITH_PARENT": @"1", @"UVM_GFX": @"frames=1"}) mutableCopy];
    [env addEntriesFromDictionary:settings];
    vm.environment = env;
    if (listener < 0 || ![vm launchAndReturnError:nil]) return false;
    vm_pid = vm.processIdentifier;
    bool ready = false;
    /* A full system's agent comes with launchd and doesn't call, so it's asked. */
    char out[64];
    for (time_t end = time(NULL) + wait_ms / 1000; !ready && time(NULL) < end && vm.running;) {
        ready = !ask_run(vsock, 3, 7070, "{\"op\":\"exec\",\"argv\":[\"/bin/echo\",\"here\"]}", out, sizeof out, 1000);
        if (!ready) usleep(10000);
    }
    close(listener);
    return ready;
}

/* Waits so long for the VM to end by itself, then asks it to shut down. */
static void vm_end(int seconds) {
    for (int i = 0; i < seconds * 10 && vm.running; i++) usleep(100000);
    if (vm.running) kill(vm_pid, SIGTERM);
    for (int i = 0; i < 150 && vm.running; i++) usleep(100000);
    if (vm.running) kill(vm_pid, SIGKILL);
    [vm waitUntilExit];
    vm_pid = 0;
    [NSFileManager.defaultManager removeItemAtPath:@(vm_dir) error:nil];
}

static NSString *exec_line(NSString *line) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:@{@"op": @"exec", @"argv": @[@"/bin/sh", @"-c", line]} options:0 error:nil] encoding:NSUTF8StringEncoding];
}

/* A line of shell in the VM: its status and what it said. */
static int say(NSString *line, NSData *input, NSMutableString *said) {
    static char piece[1 << 16];
    char kind = 0;
    int fd = ask_open(vsock, 3, 7070, exec_line(line).UTF8String), status = -1;
    for (NSUInteger o = 0; fd >= 0 && o < input.length; o += 32768) if (ask_send(fd, (const char *)input.bytes + o, (unsigned)MIN(32768, input.length - o))) break;
    for (int n; fd >= 0 && (n = ask_next(fd, &kind, piece, sizeof piece)) >= 0;) {
        const char *s = kind == ASK_EXIT ? strstr(piece, "\"status\":") : NULL;
        if (s) status = atoi(s + 9);
        if (kind == ASK_EXIT) break;
        NSString *text = [[NSString alloc] initWithBytes:piece length:(NSUInteger)n encoding:NSUTF8StringEncoding] ?: @"";
        [said appendString:text];
        printf("%s", text.UTF8String);
    }
    if (fd >= 0) close(fd);
    return status;
}

static bool bring(NSString *path, NSString *name) {
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    return d.length && !say([NSString stringWithFormat:@"head -c %lu > /private/tmp/%@", (unsigned long)d.length, name], d, nil);
}

/* One function of inside.sh, in the VM that runs. */
static bool do_inside(NSString *name, NSString *more, NSMutableString *said) {
    NSString *text = [NSString stringWithFormat:@"V=%@ B=%@ G=%s SNAP=%s\n%@\n%@\n%@\n", now->version, now->build, GROUP, SNAPSHOT, more ?: @"", inside, name];
    NSMutableString *all = said ?: [NSMutableString string];
    if (![text writeToFile:at(@"inside.sh") atomically:YES encoding:NSUTF8StringEncoding error:nil] || !bring(at(@"inside.sh"), @"inside.sh")) return false;
    say(@"bash /private/tmp/inside.sh 2>&1", nil, all);
    return [all containsString:[@"DONE " stringByAppendingString:name]];
}

/* A VM of 27.3.1's recovery with these disks, for Apple's tools on them. */
static bool workshop(NSArray<NSString *> *disks) {
    NSString *layer = [first_folder stringByAppendingPathComponent:@"layer-1.img"];
    bool up = vm_start([first_folder stringByAppendingPathComponent:@"base.img"], @{@"DISKS": [[layer stringByAppendingString:@":ro,"] stringByAppendingString:[disks componentsJoinedByString:@","]],
        @"MORE_BOOT_ARGS": @"uvm.layers=1", @"WINDOWS": @"/usr/bin/false", @"SECONDS": @"3600"}, 60000);
    NSString *wait = @"/Volumes/layer-1/bin/uvm-where --with com.apple.DiskArbitration.diskarbitrationd";
    if (!up) return wrong(@"the VM with Apple's tools didn't start"), false;
    for (int i = 0; i < 300; i++) if (!say(wait, nil, nil)) return true; else usleep(100000);
    return wrong(@"the VM with Apple's tools has no disks' service"), false;
}

/* A part of Apple's image as a raw APFS disk, NAME.raw. */
static int large(NSString *part, NSString *name) {
    NSString *raw = [name stringByAppendingString:@".raw"], *got = [name stringByAppendingString:@".got"], *image = [name stringByAppendingString:@".dmg"];
    const char *why = "";
    char magic[4] = "";
    if (there(raw)) return 0;
    NSString *half_got = [got stringByAppendingString:@".half"], *half_image = [image stringByAppendingString:@".half"];
    drop(half_got), drop(half_image);
    if (!there(image)) {
        if (!there(got) && fetch_large(part, got)) return wrong([part stringByAppendingString:@" couldn't be downloaded"]);
        int f = open(at(got).fileSystemRepresentation, O_RDONLY);
        if (f < 0 || read(f, magic, 4) != 4) return wrong(@"the download can't be read");
        close(f);
        if (memcmp(magic, "AEA1", 4)) rename(at(got).fileSystemRepresentation, at(image).fileSystemRepresentation);
        else {
            NSString *key;
            if (run_tool(@[@(getenv("UVM_KEY_TOOL") ?: beside(@"uvm-base-key").UTF8String), at(got)], &key) || !key.length) return wrong(@"Apple's key server gave no key");
            key = [@"base64:" stringByAppendingString:[key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
            NSString *part_of = [image stringByAppendingString:@".part"], *from = tight ? half_got : got;
            if (tight && rename(at(got).fileSystemRepresentation, at(half_got).fileSystemRepresentation)) return -1;
            if (opened(at(from), at(part_of), key)) return drop(part_of), drop(half_got), wrong(@"the download can't be opened");
            if (rename(at(part_of).fileSystemRepresentation, at(image).fileSystemRepresentation)) return -1;
            drop(from);
        }
    }
    NSString *fresh = [raw stringByAppendingString:@".new"];
    if (tight) {
        if (rename(at(image).fileSystemRepresentation, at(half_image).fileSystemRepresentation)) return -1;
        image = half_image;
    }
    int is = disk_unpack(at(image).fileSystemRepresentation, at(fresh).fileSystemRepresentation, tight, &why);
    if (is < 0) return drop(fresh), drop(half_image), wrong(@(why));
    if (is) fresh = image;
    if (disk_bare(at(fresh).fileSystemRepresentation, &why)) return wrong(@(why));
    if (rename(at(fresh).fileSystemRepresentation, at(raw).fileSystemRepresentation)) return -1;
    drop(image);
    return 0;
}

static int payload(NSString *im4p, NSString *to) {
    char type[5];
    int packed;
    size_t size;
    blob in = map_file(at(im4p)), p;
    return in.data && !im4p_payload(in, &p, type, &packed, &size) && keep(to, p.data, p.len) ? 0 : wrong([im4p stringByAppendingString:@" can't be read"]);
}

static int small_parts(void) {
    NSMutableArray *all = [@[@[@"SystemVolume", @"root_hash"], @[@"StaticTrustCache", @"trust"], @[@"Ap,SystemVolumeCanonicalMetadata", @"mtree"]] mutableCopy];
    if (now->libraries) [all addObjectsFromArray:@[@[@"Cryptex1,SystemVolume", @"os.root_hash"], @[@"Cryptex1,SystemTrustCache", @"os.trustcache"], @[@"Cryptex1,AppVolume", @"app.root_hash"], @[@"Cryptex1,AppTrustCache", @"app.trustcache"]]];
    for (NSArray *a in all) {
        NSString *file = [a[1] stringByAppendingString:@".im4p"];
        if (!there(file) && fetch_part(a[0], file)) return wrong([a[0] stringByAppendingString:@" couldn't be downloaded"]);
    }
    if (payload(@"root_hash.im4p", @"root_hash.bin") || payload(@"trust.im4p", @"base-trust.raw")) return -1;
    if (now->libraries && (payload(@"os.trustcache.im4p", @"os.trust") || payload(@"app.trustcache.im4p", @"app.trust"))) return -1;
    if (there(@"list/mtree.txt")) return 0;
    const char *why = "";
    if (payload(@"mtree.im4p", @"mtree.bin")) return -1;
    int is = chunks_unpack(at(@"mtree.bin").fileSystemRepresentation, at(@"mtree.aar").fileSystemRepresentation, &why);
    if (is < 0) return wrong(@(why));
    mkdir(at(@"list").fileSystemRepresentation, 0700);
    run_tool(@[@"/usr/bin/aa", @"extract", @"-d", at(@"list"), @"-i", at(is ? @"mtree.bin" : @"mtree.aar")], NULL);
    drop(@"mtree.aar"), drop(@"mtree.bin");
    return there(@"list/mtree.txt") ? 0 : wrong(@"Apple's list of the system's files can't be opened");
}

/* The VM's number, made up here. Apple's ticket is for it, and the kernel compares it. */
static NSString *number(void) {
    if (!there(@"system-id")) {
        uint64_t n = ((uint64_t)arc4random_uniform(1 << 24) << 32 | arc4random()) | 1;
        [[NSString stringWithFormat:@"%016llx%08x%08x", n, arc4random(), arc4random()] writeToFile:at(@"system-id") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return [[NSString stringWithContentsOfFile:at(@"system-id") encoding:NSUTF8StringEncoding error:nil] substringToIndex:16];
}

/* One request to Apple's signing service, for the two images with libraries. It holds what Apple's manifest says of them, the made-up number and random numbers, and nothing of this Mac. */
static int ticket(bool send) {
    static const uint8_t apple_root[32] = {0xb0, 0xb1, 0x73, 0x0e, 0xcb, 0xc7, 0xff, 0x45, 0x05, 0x14, 0x2c, 0x49, 0xf1, 0x29, 0x5e, 0x6e, 0xda, 0x6b, 0xca, 0xed, 0x7e, 0x2c, 0x68, 0xc5, 0xbe, 0x91, 0xb5, 0xa1, 0x10, 0x01, 0xf0, 0x24};
    NSString *im4m = @"ticket/cryptex1-Cryptex1-Ticket.im4m";
    if (there(im4m)) return 0;
    NSArray *ask = @[beside(@"uvm-ticket"), now->version, image_address(now->version), [@"0x" stringByAppendingString:number()], at(@"ticket"), @"cryptex1"];
    if (run(ask, @{@"DRY": @"1"}, at(@"ticket.txt"))) return wrong(@"the request to Apple's signing service couldn't be made");
    if (!send) return printf("%s", [NSString stringWithContentsOfFile:at(@"ticket.txt") encoding:NSUTF8StringEncoding error:nil].UTF8String), find_certificate("/System/Library/Keychains/SystemRootCertificates.keychain", apple_root) ? 0 : -1;
    char *root = find_certificate("/System/Library/Keychains/SystemRootCertificates.keychain", apple_root);
    if (!root) return wrong(@"macOS's list of certificates lacks Apple's own");
    bool kept = keep(@"apple-root.pem", root, strlen(root));
    free(root);
    if (!kept || run(ask, @{@"CURL_CA_BUNDLE": at(@"apple-root.pem")}, at(@"ticket.txt")) || !there(im4m)) return wrong(@"Apple's signing service gave no ticket for this version");
    return 0;
}

static int system_disk(void) {
    const char *why = "";
    const uint8_t group[16] = {0x7c, 0x1e, 0x1f, 0x0a, 0x27, 0x31, 0x4c, 0x91, 0x9a, 0x00, 0x5e, 0x5d, 0x1a, 0x5a, 0x00, 0x01};
    if (there(@"uuids.txt")) return 0;
    if (!there(@"os.raw") && !room_for(27, 20, @"The system")) return -1;
    step(@"2 of 6: the system, from Apple");
    if (large(@"OS", @"os")) return -1;
    step(@"3 of 6: the disk, sealed by Apple's own tools and checked against Apple's hash");
    drop(@"base.img");
    if (clonefile(at(@"os.raw").fileSystemRepresentation, at(@"base.img").fileSystemRepresentation, 0)) return wrong(@"the disk can't be copied");
    if (disk_group(at(@"base.img").fileSystemRepresentation, group, &why)) return wrong(@(why));
    if (truncate(at(@"base.img").fileSystemRepresentation, (off_t)ROOM_GB << 30)) return wrong(@"the disk can't grow");
    [NSFileManager.defaultManager copyItemAtPath:at(@"trustcache.raw") toPath:at(@"ramdisk.raw.trust") error:nil];
    NSMutableString *said = [NSMutableString string];
    NSString *tools = at(@"ramdisk.raw");
    if (now->old) {
        /* As it was tried on a Mac: 27.3.1's tools seal macOS 11 too. */
        tools = at(@"tools.raw");
        drop(@"tools.raw"), drop(@"tools.raw.trust");
        if (clonefile([first_folder stringByAppendingPathComponent:@"ramdisk.raw"].fileSystemRepresentation, tools.fileSystemRepresentation, 0) ||
            clonefile([first_folder stringByAppendingPathComponent:@"trustcache.raw"].fileSystemRepresentation, at(@"tools.raw.trust").fileSystemRepresentation, 0)) return wrong(@"27.3.1's tools can't be copied");
    }
    bool good = workshop(@[[tools stringByAppendingString:@":ro"], at(@"base.img")]) && bring(at(@"list/mtree.txt"), @"mtree.txt") &&
                bring(at(@"root_hash.im4p"), @"root_hash.im4p") && do_inside(@"seal", nil, said);
    vm_end(0);
    if (!good) return wrong(@"the system's disk couldn't be made");
    NSMutableString *ids = [NSMutableString string];
    for (NSString *l in [said componentsSeparatedByString:@"\n"]) if ([l hasPrefix:@"UUID "]) [ids appendFormat:@"%@\n", l];
    [ids writeToFile:at(@"uuids.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    drop(@"os.raw");
    return 0;
}

static NSString *volume(NSString *name) {
    for (NSString *l in [[NSString stringWithContentsOfFile:at(@"uuids.txt") encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
        NSArray *w = [l componentsSeparatedByString:@" "];
        if (w.count == 3 && [w[1] isEqual:name]) return w[2];
    }
    return @"";
}

static long long size_of(NSString *name) { struct stat s; return stat(at(name).fileSystemRepresentation, &s) ? 0 : (long long)s.st_size; }

static int libraries(void) {
    if (!now->libraries || there(@"libraries.txt")) return 0;
    if (!there(@"app.raw") && !room_for(14, 12, @"The libraries")) return -1;
    step(@"4 of 6: libraries and Safari, from Apple, and Apple's ticket for them");
    if (large(@"Cryptex1,SystemOS", @"osc") || large(@"Cryptex1,AppOS", @"app") || ticket(true)) return -1;
    NSString *more = [NSString stringWithFormat:@"N=%llx SIZES='os:%lld app:%lld'", strtoull(number().UTF8String, NULL, 16), size_of(@"osc.raw"), size_of(@"app.raw")];
    bool good = workshop(@[at(@"base.img"), [at(@"osc.raw") stringByAppendingString:@":ro"], [at(@"app.raw") stringByAppendingString:@":ro"]]);
    for (NSString *n in @[@"os.root_hash", @"os.trustcache", @"app.root_hash", @"app.trustcache"])
        good = good && bring(at([n stringByAppendingString:@".im4p"]), [n stringByReplacingOccurrencesOfString:@"." withString:@".dmg."]);
    good = good && bring(at(@"ticket/cryptex1-Cryptex1-Ticket.im4m"), @"ticket.im4m") && do_inside(@"libraries", more, nil);
    vm_end(0);
    if (!good) return wrong(@"the libraries couldn't be put onto the disk");
    keep(@"libraries.txt", "done\n", 5);
    drop(@"osc.raw"), drop(@"app.raw");
    return 0;
}

static int helper_disk(void) {
    NSString *shared = [[first_folder stringByAppendingPathComponent:@"full-macos"] stringByAppendingPathComponent:now->old ? @"helper-11.img" : @"helper.img"], *fresh = @"helper.new";
    const char *why = "";
    if (there(@"helper.img")) return 0;
    if (access(shared.fileSystemRepresentation, R_OK)) {
        drop(fresh);
        int f = open(at(fresh).fileSystemRepresentation, O_WRONLY | O_CREAT, 0600);
        if (f < 0 || ftruncate(f, 5000ll << 20)) return wrong(@"the helper's disk can't be made");
        close(f);
        /* macOS 11 can't read a container that 27.3.1 has made, so its own tool makes that one. */
        NSArray *own = now->old ? @[[at(@"base.img") stringByAppendingString:@":ro"]] : @[];
        if (now->old) [NSFileManager.defaultManager copyItemAtPath:at(@"base-trust.raw") toPath:at(@"base.img.trust") error:nil];
        bool good = workshop([own arrayByAddingObject:at(fresh)]) && do_inside(@"helper", now->old ? @"OLD=1" : nil, nil);
        vm_end(0);
        drop(@"base.img.trust");
        if (!good || disk_role(at(fresh).fileSystemRepresentation, "xarts", 0x100, &why)) return wrong(good ? @(why) : @"the helper's disk couldn't be made");
        if (rename(at(fresh).fileSystemRepresentation, shared.fileSystemRepresentation)) return -1;
    }
    return clonefile(shared.fileSystemRepresentation, at(@"helper.img").fileSystemRepresentation, 0) ? wrong(@"the helper's disk can't be copied") : 0;
}

static int agent(void) {
    if (there(@"agent.txt")) return 0;
    NSMutableArray *ours = [@[beside(@"uvm-init"), beside(@"uvm-window")] mutableCopy];
    NSString *card = at(@"card/System/Library/Extensions");
    if (now->old && old_fetch_card(now->version)) return wrong(@"what the graphics card needs couldn't be downloaded");
    bool with = now->old && !access(at(@"card/complete").fileSystemRepresentation, F_OK);
    if (with && run_tool(@[@"/usr/bin/tar", @"-cf", at(@"card.tar"), @"-C", card, @"."], NULL)) return wrong(@"what the graphics card needs can't be packed");
    if (with) [ours addObject:card];
    bool good = workshop(@[at(@"base.img")]) && bring(beside(@"uvm-init"), @"uvm-init") && bring(beside(@"uvm-window"), @"uvm-window") && (!with || bring(at(@"card.tar"), @"card.tar")) && do_inside(@"agent", nil, nil);
    vm_end(0);
    drop(@"card.tar");
    if (!good) return wrong(@"our agent couldn't be put onto the disk");
    trust_all(ours, at(@"ours"));
    [volume(@"system") writeToFile:at(@"base-volume.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    /* What iBoot hands over: 48 bytes that name its ticket, which nobody compares here, and Apple's hash of the system volume. */
    NSMutableData *root = [NSMutableData dataWithLength:CC_SHA384_DIGEST_LENGTH];
    arc4random_buf(root.mutableBytes, root.length);
    [root appendData:[NSData dataWithContentsOfFile:at(@"root_hash.bin")]];
    [root writeToFile:at(@"root.boot") atomically:YES];
    if (now->kernel_text) {
        /* AppleImage4 waits for a resource that only the driver of a settings store publishes, and the VM has none. */
        NSMutableData *k = [[NSData dataWithContentsOfFile:at(@"kernel.raw")] mutableCopy];
        const char *tag = "<key>IOResourceMatch</key>", *was = "<string>IONVRAM</string>", *is = "<string>IOKit</string>  ";
        uint8_t *p = k.mutableBytes, *end = p + k.length;
        int n = 0;
        while ((p = memmem(p, (size_t)(end - p), tag, strlen(tag)))) {
            p += strlen(tag);
            while (p < end && *p && strchr(" \t\n", *p)) p++;
            if ((size_t)(end - p) > strlen(was) && !memcmp(p, was, strlen(was))) memcpy(p, is, strlen(is)), n++;
        }
        if (n) [k writeToFile:at(@"kernel.raw") atomically:YES];
        else if (!there(@"kernel-text.txt")) return wrong(@"the kernel isn't the one that this change is for");
        keep(@"kernel-text.txt", "changed\n", 8);
    }
    keep(@"agent.txt", "done\n", 5);
    return 0;
}

static NSString *ticket_hash(void) {
    NSData *im4m = there(@"ticket-hash") ? nil : [NSData dataWithContentsOfFile:at(@"ticket/cryptex1-Cryptex1-Ticket.im4m")];
    uint8_t sum[CC_SHA384_DIGEST_LENGTH];
    if (im4m) CC_SHA384(im4m.bytes, (CC_LONG)im4m.length, sum), keep(@"ticket-hash", sum, sizeof sum);
    return at(@"ticket-hash");
}

static NSDictionary *settings(NSString *writes, NSString *helper, NSDictionary *more) {
    NSMutableArray *trust = [NSMutableArray array];
    for (NSString *n in @[@"os.trust", @"app.trust", @"ours.trust"]) if (there(n)) [trust addObject:at(n)];
    if (getenv("UVM_TESTS_TRUST")) [trust addObject:@(getenv("UVM_TESTS_TRUST"))];
    NSMutableDictionary *all = [@{@"UVM_FULL": [NSString stringWithFormat:@"%@ %s %@", volume(@"preboot"), GROUP, volume(@"system")], @"UVM_MATCH": @"1", @"UVM_BOOT_GROUP": @"1", @"UVM_SNAPSHOT": @SNAPSHOT, @"UVM_JUMP": @"",
        @"UVM_BLOB": at(@"root.boot"), @"UVM_TRUST": [trust componentsJoinedByString:@":"], @"DISKS": helper, @"WRITES": writes, @"MEM": @"8G", @"CPUS": sysconf(_SC_NPROCESSORS_ONLN) < 8 ? @"4" : @"8", @"NET": @"1", @"DRIVER_LIST": @"apple",
        @"WINDOWS": @"/usr/bin/false", @"BOOT_ARGS": @(getenv("UVM_FULL_ARGS") ?: "serial=0 wdt=-1 keepsyms=1 +no-restore")} mutableCopy];
    if (getenv("UVM_FULL_WORDS")) all[@"UVM_WORDS"] = @(getenv("UVM_FULL_WORDS"));
    else if (now->words) all[@"UVM_WORDS"] = now->words;
    else {
        blob kernel = map_file(at(@"kernel.raw"));
        char words[80] = "";
        if (kernel.data) full_words(kernel.data, kernel.len, words, sizeof words);
        if (*words) all[@"UVM_WORDS"] = @(words);
    }
    if (now->ticket_hash) all[@"UVM_SPIH"] = ticket_hash();
    if (now->old) {
        /* By a matching rule its kernel takes the volume itself and not the sealed snapshot. The prepared sandbox rules are for 12 and later. */
        for (NSString *n in @[@"UVM_MATCH", @"UVM_BOOT_GROUP", @"UVM_SNAPSHOT"]) [all removeObjectForKey:n];
        all[@"UVM_RULES"] = @"0", all[@"SCREEN"] = release_drivers(release_named(now->version)) ? @"metal" : @"plain";
    }
    if (strcmp(getenv("UVM_KEEP") ?: "1", "0") && strcmp(getenv("UVM_VMM_SECURE") ?: "0", "1")) {
        all[@"UVM_SHADERS"] = at(@"kept");
        mkdir(at(@"kept").fileSystemRepresentation, 0700);
    }
    [all addEntriesFromDictionary:more];
    return all;
}

static int test_user(void) {
    if (there(@"user.img")) return 0;
    drop(@"user.new");
    for (NSString *what in @[@"user", @"settle", @"look"]) {
        bool good = vm_start(at(@"base.img"), settings(at(@"user.new"), at(@"helper.img"), @{@"SECONDS": @"240", @"PICTURE": at([what stringByAppendingString:@".png"])}), 90000);
        if (good) sleep([what isEqual:@"user"] ? 12 : [what isEqual:@"settle"] ? 25 : 40);
        good = good && do_inside(what, nil, nil);
        vm_end(good ? 60 : 0);
        if (!good) return wrong([what isEqual:@"look"] ? @"the desktop didn't come" : @"the full system didn't get its test user");
    }
    return rename(at(@"user.new").fileSystemRepresentation, at(@"user.img").fileSystemRepresentation);
}

static int begin(NSString *version, NSString *first) {
    now = release_of(version);
    if (!now) return wrong([@"there is no full macOS for " stringByAppendingString:version]);
    signal(SIGTERM, end_by_signal), signal(SIGINT, end_by_signal), signal(SIGPIPE, SIG_IGN);
    first_folder = first, folder = full_folder(first, version);
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return use_begin(folder.fileSystemRepresentation) || use_begin(first.fileSystemRepresentation) ? -1 : 0;
}

int full_parts(NSString *version, NSString *first) {
    if (begin(version, first)) return 1;
    use_folder(folder);
    int bad = small_parts() || (now->libraries && (large(@"Cryptex1,AppOS", @"app") || ticket(false)));
    printf(bad ? "stopped\n" : "ready\n");
    return bad ? 1 : 0;
}

int full_make(NSString *version, NSString *first) {
    if (begin(version, first)) return -1;
    int making = use_making(folder.fileSystemRepresentation), bad = 0;
    if (!there(@"user.img")) {
        step(@"1 of 6: 27.3.1's recovery, whose tools make the disk, and the version's own kernel");
        /* An experiments session can't open Apple's disk images, so it brings the finished files. */
        if (!getenv("UVM_LAB") || access([first stringByAppendingPathComponent:@"base.img"].fileSystemRepresentation, R_OK)) bad = run(@[beside(@"uvm-boot-test"), @"get", @"27.3.1"], @{@"UVM_CACHE": first}, nil);
        use_folder(folder);
        bad = bad || fetch_all(nil) || small_parts() || system_disk() || libraries();
        if (!bad) step(@"5 of 6: the helper's disk and our agent");
        bad = bad || helper_disk() || agent();
        if (!bad) step(@"6 of 6: a test user, and the first look at the desktop");
        bad = bad || test_user();
    }
    use_made(making);
    base_clean();
    printf(bad ? "stopped: the full macOS isn't ready. The next try goes on after the last whole step\n" : "ready\n");
    return bad ? 1 : 0;
}

int full_delete(NSString *version, NSString *first) {
    folder = full_folder(first, version);
    NSString *image = at(@"base.img");
    const char *files[] = {image.fileSystemRepresentation};
    if (!there(@"base.img") && access(folder.fileSystemRepresentation, F_OK)) return printf("deleted\n"), 0;
    if (!use_none(folder.fileSystemRepresentation) || use_open(files, 1)) return wrong(@"a VM uses this system's files, so they stay"), 1;
    if (![NSFileManager.defaultManager removeItemAtPath:folder error:nil]) return wrong(@"not all files could be deleted"), 1;
    printf("deleted\n");
    return 0;
}

/* Each start gets copies of the disks, which go with it. */
static bool copies_of(NSString *user, NSString *writes, NSString *helper) {
    unlink(writes.fileSystemRepresentation), unlink(helper.fileSystemRepresentation);
    return !clonefile(at(user).fileSystemRepresentation, writes.fileSystemRepresentation, 0) && !clonefile(at(@"helper.img").fileSystemRepresentation, helper.fileSystemRepresentation, 0);
}

/* The desktop doesn't come back on a disk that is prepared for single apps, so it's one of its own. It shares its blocks with the first. The number goes up with what alone in inside.sh writes. */
#define ALONE @"alone-4.img"
static bool alone_disk(NSString *writes, NSString *helper) {
    int making = use_making(folder.fileSystemRepresentation);
    bool good = there(ALONE);
    if (!good) {
        step(@"second disk: for single apps, once, out of the desktop's. They start without the desktop there");
        good = room_for(2, 2, @"The second disk") && copies_of(@"user.img", writes, helper) && vm_start(at(@"base.img"), settings(writes, helper, @{@"SECONDS": @"240"}), 90000) && do_inside(@"alone", nil, nil);
        if (vm_pid) vm_end(60);
        good = good && !rename(writes.fileSystemRepresentation, at(ALONE).fileSystemRepresentation);
    }
    use_made(making);
    return good;
}

int full_open(NSString *version, NSString *first, NSString *app) {
    int bad = full_make(version, first);
    if (bad) return bad;
    if ([app containsString:@"'"]) return wrong(@"this app's name can't be passed on"), 1;
    char copies[NEW_FOLDER];
    if (!new_folder(copies)) return 1;
    NSString *writes = [@(copies) stringByAppendingPathComponent:@"writes"], *helper = [@(copies) stringByAppendingPathComponent:@"helper.img"];
    left[0] = strdup(writes.fileSystemRepresentation), left[1] = strdup(helper.fileSystemRepresentation);
    bool alone = app && now->one_app;
    if (alone && !alone_disk(writes, helper)) alone = false, printf("the disk for single apps couldn't be made, so the app opens on the desktop\n");
    if (!copies_of(alone ? ALONE : @"user.img", writes, helper)) return wrong(@"the disks can't be copied"), 1;
    step(@"the VM starts");
    CFAbsoluteTime from = CFAbsoluteTimeGetCurrent();
    bool tests = getenv("UVM_TESTS") != NULL;
    bool up = vm_start(at(@"base.img"), settings(writes, helper, @{@"WINDOWS": tests ? @"/usr/bin/false" : @"/Library/uvm/hands", tests ? @"UVM_TESTS" : @"UVM_WHOLE": @"always", @"SECONDS": @(getenv("UVM_SECONDS") ?: "1200"), @"PICTURE": at(@"screen.png")}), 90000);
    if (!up) wrong(@"the full system didn't answer");
    else {
        printf("the full system answers after %.2f s\n", CFAbsoluteTimeGetCurrent() - from);
        if (tests) printf("tests: vm %.0f %s\n", (CFAbsoluteTimeGetCurrent() - from) * 1000, vm_dir), fflush(stdout);
        if (alone) {
            int no = say([NSString stringWithFormat:@"exec /Library/uvm/open-app 501 '%@'", app], nil, nil);
            if (no) wrong([NSString stringWithFormat:@"the app isn't in front yet: %d", no]);
            else printf("first window: the app is in front after %.2f s, alone, without the desktop\n", CFAbsoluteTimeGetCurrent() - from);
        } else {
            NSMutableString *said = [NSMutableString string];
            say(@"for i in $(seq 600); do pgrep -x Finder > /dev/null && pgrep -x Dock > /dev/null && exec echo there; sleep 0.1; done", nil, said);
            bool desktop = [said containsString:@"there"];
            if (desktop) printf("first window: its desktop after %.2f s\n", CFAbsoluteTimeGetCurrent() - from);
            else wrong(@"no desktop came within a minute");
            if (tests) printf("tests: screen %.0f\n", desktop ? (CFAbsoluteTimeGetCurrent() - from) * 1000 : 0);
            if (desktop && app) say([NSString stringWithFormat:@"for i in 1 2; do launchctl asuser 501 sudo -u tester open '%@'; sleep 2; done", app], nil, nil); /* Finder comes to the front once more at the end of the login */
        }
        fflush(stdout);
        while (vm.running) sleep(1);
    }
    vm_end(0);
    [NSFileManager.defaultManager removeItemAtPath:@(copies) error:nil];
    return up ? 0 : 1;
}

#include "without.h"

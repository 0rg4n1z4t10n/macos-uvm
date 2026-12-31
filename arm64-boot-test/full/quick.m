#import "quick.h"
#import "full.h"
#import "drive.h"
#import <CommonCrypto/CommonDigest.h>
#include <sys/clonefile.h>
#include <sys/mount.h>
#include <sys/sysctl.h>

/* The number goes up with what the disks hold. */
#define MADE "3"
#define VERSION_OF @"27.3.1"
#define TOOLS "/usr/local/uvm"
#define SYSTEM TOOLS "/system"

static const struct { const char *name, *text; } FILES[] = {
#include "quick.inc"
};
static NSString *full, *folder, *copies;
static NSString *at(NSString *name) { return [folder stringByAppendingPathComponent:name]; }
static bool there(NSString *path) { return !access(path.fileSystemRepresentation, R_OK); }
static int wrong(NSString *what) { return printf("error: %s\n", what.UTF8String), fflush(stdout), -1; }
static void step(NSString *what) { printf("step %s\n", what.UTF8String), fflush(stdout); }
static bool copy(NSString *from, NSString *to) { return unlink(to.fileSystemRepresentation), !clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, 0); }
static bool empty_disk(NSString *path, uint64_t size) {
    unlink(path.fileSystemRepresentation);
    int f = open(path.fileSystemRepresentation, O_CREAT | O_RDWR, 0600);
    return f >= 0 && !ftruncate(f, (off_t)size) && !close(f);
}

/* What the disks were made from: this program's scripts and tools, and the disk that the VM starts from. */
static NSString *made_for(void) {
    CC_SHA256_CTX c;
    uint8_t sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Init(&c);
    CC_SHA256_Update(&c, MADE, sizeof MADE);
    for (size_t i = 0; i < sizeof FILES / sizeof *FILES; i++) CC_SHA256_Update(&c, FILES[i].text, (CC_LONG)strlen(FILES[i].text));
    NSArray *files = @[beside(@"uvm-session"), beside(@"uvm-bind"), in_cache(@"base-recipe.txt"), [full stringByAppendingPathComponent:@"base-volume.txt"]];
    for (NSString *f in files) {
        NSData *d = [NSData dataWithContentsOfFile:f];
        CC_SHA256_Update(&c, d.bytes, (CC_LONG)d.length);
    }
    CC_SHA256_Final(sum, &c);
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < 12; i++) [s appendFormat:@"%02x", sum[i]];
    return s;
}

/* DISKS go beside the full system's. SYSTEM_TOO: the full system takes the place of the disk that the VM starts from. */
static NSDictionary *environment(NSString *writes, NSArray<NSString *> *disks, bool system_too) {
    uint64_t memory = 0;
    size_t n = sizeof memory;
    sysctlbyname("hw.memsize", &memory, &n, NULL, 0);
    NSMutableArray *all = [@[[[full stringByAppendingPathComponent:@"base.img"] stringByAppendingString:@":ro"]] mutableCopy], *trust = [NSMutableArray array];
    [all addObjectsFromArray:disks];
    for (NSString *t in @[@"base-trust.raw", @"os.trust", @"app.trust"]) [trust addObject:[full stringByAppendingPathComponent:t]];
    [trust addObject:at(@"tools.trust")];
    NSMutableDictionary *env = [@{@"UVM_LAB_DISKS": [all componentsJoinedByString:@","], @"UVM_TRUST": [trust componentsJoinedByString:@":"], @"WRITES": writes, @"MEM": memory >= 24ull << 30 ? @"8G" : @"6G", @"CPUS": @"6"} mutableCopy];
    if (system_too) [env addEntriesFromDictionary:@{@"BOOT_ARGS": @"serial=0 uvm.system=1 launchd_unsecure_cache=1", @"UVM_SYSTEM": @"1", @"UVM_NOT_RECOVERY": @"1", @"UVM_WINDOWS": @TOOLS "/uvm-session open 501 tester /Volumes/layer-1/bin/uvm-window"}];
    return env;
}

static Run *vm_run;
static NSString *vm;
static bool vm_start(NSDictionary *env, NSString *log) {
    NSMutableDictionary *more = [env mutableCopy];
    [more addEntriesFromDictionary:@{@"UVM_TESTS": @"1", @"UVM_SECONDS": @"600", @"UVM_START": @"echo by hand > /private/tmp/s", @"WINDOWS": @"/usr/bin/false"}];
    vm_run = start(@[@"open", @"terminal"], more, at(log));
    NSString *l = nil, *up = nil;
    const double until = now() + 180;
    while (vm_run && now() < until && vm_run.task.running && !stopped && !(up = line_with(vm_run, @"tests: screen "))) usleep(20000);
    if (!up || !(l = line_with(vm_run, @"tests: vm "))) return false;
    NSArray<NSString *> *w = [[l substringFromIndex:[l rangeOfString:@"tests: vm "].location + 10] componentsSeparatedByString:@" "];
    vm = [[w subarrayWithRange:NSMakeRange(1, w.count - 1)] componentsJoinedByString:@" "];
    return [up componentsSeparatedByString:@"screen "].lastObject.intValue > 0;
}
static NSData *from_vm(NSString *line, double seconds) {
    NSMutableData *d = [NSMutableData data];
    return inside(vm, line, nil, seconds, d) ? nil : d;
}
static bool in_vm(NSString *line, double seconds) {
    NSMutableData *d = [NSMutableData data];
    const int status = inside(vm, line, nil, seconds, d);
    if (status) printf("in the VM: %d %s\n%s\n", status, line.UTF8String, ((NSString *)([[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"")).UTF8String);
    return !status;
}
static NSString *file(NSString *name) {
    for (size_t i = 0; i < sizeof FILES / sizeof *FILES; i++) if ([name isEqual:@(FILES[i].name)]) return @(FILES[i].text);
    return nil;
}

/* The full system's jobs in launchd's list, on request only, beside those that Recovery keeps, and a file for each. */
static bool jobs(NSData *whole, NSData *kept, NSString *agents) {
    NSMutableDictionary *all = [[NSPropertyListSerialization propertyListWithData:whole options:0 format:NULL error:nil] mutableCopy];
    NSDictionary *own = [NSPropertyListSerialization propertyListWithData:kept options:0 format:NULL error:nil];
    NSMutableDictionary *list = [own[@"LaunchDaemons"] mutableCopy];
    /* Not even on request: a program that asks for the login window would get it, and it covers the screen. The next four are the desktop's. The system's own opendirectoryd is there already, and nobody reads the logs. */
    NSMutableSet *have = [NSMutableSet setWithArray:@[@"com.apple.loginwindow", @"com.apple.logind", @"com.apple.Dock.agent", @"com.apple.SystemUIServer.agent", @"com.apple.talagent", @"com.apple.WindowManager.agent",
                                                      @"com.apple.opendirectoryd", @"com.apple.logd", @"com.apple.diagnosticd", @"com.apple.analyticsd"]];
    if (!all[@"LaunchDaemons"] || !list.count) return false;
    for (NSDictionary *j in list.allValues) if (j[@"Label"]) [have addObject:j[@"Label"]];
    NSMutableDictionary *more = [NSMutableDictionary dictionary];
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:agents error:nil]) {
        NSDictionary *j = [NSDictionary dictionaryWithContentsOfFile:[agents stringByAppendingPathComponent:f]];
        if (j) more[[@"/System/Library/LaunchAgents/" stringByAppendingString:f]] = j;
    }
    NSString *files = at(@"jobs");
    [NSFileManager.defaultManager removeItemAtPath:files error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:files withIntermediateDirectories:YES attributes:nil error:nil];
    int n = 0;
    for (NSDictionary *part in @[all[@"LaunchDaemons"], all[@"LaunchAgents"] ?: more])
        for (NSString *path in part) {
            NSMutableDictionary *j = [part[path] mutableCopy];
            NSString *label = j[@"Label"];
            if (!label || [have containsObject:label] || !j[@"MachServices"]) continue;
            [have addObject:label];
            for (NSString *k in @[@"RunAtLoad", @"KeepAlive", @"LimitLoadToSessionType", @"LimitLoadToHardware", @"LimitLoadFromHardware", @"LimitLoadToVariant", @"LimitLoadFromVariant", @"LimitLoadToBootMode", @"LimitLoadFromBootMode", @"LaunchEvents", @"StartInterval",
                                  @"StartCalendarInterval", @"WatchPaths", @"QueueDirectories", @"StartOnMount", @"Sockets", @"Disabled", @"_LimitLoadToBootMode", @"_PanicOnCrash", @"_PanicOnConsecutiveCrash"]) [j removeObjectForKey:k];
            list[path] = j, n++;
            if (![[NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:[files stringByAppendingFormat:@"/%@.plist", label] atomically:YES]) return false;
        }
    all[@"LaunchDaemons"] = list;
    printf("%d services of the full system, on request\n", n);
    return n > 300 && [[NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:at(@"launchd.plist") atomically:YES];
}

static bool tar(NSArray *args) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/tar"], t.arguments = args;
    if (![t launchAndReturnError:nil]) return false;
    [t waitUntilExit];
    return !t.terminationStatus;
}

/* The first VM: Recovery, whose disk gets our tools and the list of services. */
static bool tools(void) {
    if (!vm_start(environment(at(@"tools.new"), @[], false), @"1.txt")) return wrong(@"the VM that gets the tools didn't start"), false;
    /* Recovery mounts the volume itself, sooner or later. */
    NSString *system = @"for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do P=$(mount | sed -n 's#^/dev/disk[0-9]*s1 on \\(/Volumes/.*\\) (apfs, sealed.*#\\1#p' | head -1); [ -e \"$P/System/Library/xpc/launchd.plist\" ] && break; sleep 0.5; done; cd \"$P/System/Library\" && exec ";
    NSData *whole = from_vm([system stringByAppendingString:@"cat xpc/launchd.plist"], 30), *kept = from_vm(@"exec cat /System/Library/xpc/launchd.plist", 20), *agents = from_vm([system stringByAppendingString:@"tar cf - LaunchAgents 2> /dev/null"], 30);
    [agents writeToFile:at(@"agents.tar") atomically:YES];
    bool good = whole.length && kept.length && agents.length && tar(@[@"xf", at(@"agents.tar"), @"-C", folder]) && jobs(whole, kept, at(@"LaunchAgents"));
    if (!good) return printf("services %lu, own %lu, files %lu bytes\n", (unsigned long)whole.length, (unsigned long)kept.length, (unsigned long)agents.length), in_vm(@"ls /dev/disk*; mount; exit 1", 10), end(vm_run), wrong(@"the full system's list of services can't be read"), false;
    if (!tar(@[@"czf", at(@"jobs.tgz"), @"-C", at(@"jobs"), @"."])) return false;
    good = in_vm(@"mount -uw / && mkdir -p " SYSTEM "/LaunchDaemons", 20) && put(vm, [NSData dataWithContentsOfFile:beside(@"uvm-bind")], @TOOLS "/uvm-bind", @"755") && put(vm, [NSData dataWithContentsOfFile:beside(@"uvm-session")], @TOOLS "/uvm-session", @"755") &&
           put(vm, [NSData dataWithContentsOfFile:at(@"launchd.plist")], @SYSTEM "/launchd.plist", @"644") && put(vm, [NSData dataWithContentsOfFile:at(@"jobs.tgz")], @SYSTEM "/jobs.tgz", @"644");
    for (NSString *n in @[@"mount.sh", @"folders.sh", @"tester.plist", @"user.plist"]) good = good && put(vm, [file(n) dataUsingEncoding:NSUTF8StringEncoding], [@SYSTEM "/" stringByAppendingString:n], @"644");
    good = good && put(vm, [file(@"services-off.txt") dataUsingEncoding:NSUTF8StringEncoding], @SYSTEM "/off.txt", @"644") &&
           in_vm(@"cd " SYSTEM " && tar xzf jobs.tgz -C LaunchDaemons && rm jobs.tgz && chown -R 0:0 . LaunchDaemons && echo 1 > session && sync && mount -ur /; sync", 40);
    end(vm_run);
    return good;
}

/* The second: the full system in a user's session. Each app that opens for the first time leaves what macOS works out only once: which app opens what, icons, fonts, the card's programs. */
static bool first_look(void) {
    if (!copy(at(@"tools.new"), at(@"look.writes")) || !empty_disk(at(@"home.img"), 8ull << 30) || !vm_start(environment(at(@"look.writes"), @[at(@"home.img")], true), @"2.txt")) return wrong(@"the full system didn't start on Recovery's kernel"), false;
    bool good = in_vm(@"[ -e /System/Applications ] && [ -e /System/Volumes/FieldService" SYSTEM "/session ]", 10);
    for (NSString *app in @[@"Utilities/Terminal", @"Calculator", @"Notes", @"TextEdit", @"System Settings"]) {
        printf("%s\n", app.lastPathComponent.UTF8String), fflush(stdout);
        good = good && in_vm([NSString stringWithFormat:@"export HOME=/Users/tester USER=tester LOGNAME=tester; cd /; (" TOOLS "/uvm-session in 501 tester '/System/Applications/%@.app' > /private/tmp/s 2>&1 &) > /dev/null 2>&1; sleep 8", app], 30);
    }
    good = good && in_vm([file(@"kept.sh") stringByAppendingString:@"\n"], 60);
    NSData *kept = good ? from_vm(@"exec cat /private/tmp/kept.tar", 60) : nil;
    good = good && kept.length > 1 << 20 && [kept writeToFile:at(@"kept.tar") atomically:YES] && put(vm, [file(@"home-disk.sh") dataUsingEncoding:NSUTF8StringEncoding], @"/private/tmp/home-disk.sh", @"755") &&
           in_vm(@"for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/rdisk$d ] && [ -z \"$(dd if=/dev/rdisk$d bs=65536 count=16 2>/dev/null | LC_ALL=C tr -d '\\0' | head -c 1)\" ] && break; done; ln -s /System/Volumes/FieldService/usr/local/uvm /usr/local/uvm 2> /dev/null; "
                 /* The one that the session's first login makes doesn't open again with the password it was given. */
                 "mkdir /private/tmp/new && chown 501 /private/tmp/new && HOME=/Users/tester USER=tester " TOOLS "/uvm-session in 501 tester /usr/bin/security create-keychain -p tester /private/tmp/new/login.keychain-db && "
                 "bash /private/tmp/home-disk.sh /dev/disk$d /private/tmp/new/login.keychain-db && sync", 60);
    end(vm_run);
    return good || (wrong(@"what the first starts leave couldn't be kept"), false);
}

/* The third puts that beside the tools, and the fourth lays out all folders on a disk of their own, so that no start has to. */
static bool places(void) {
    if (!copy(at(@"tools.new"), at(@"look.writes")) || !vm_start(environment(at(@"look.writes"), @[], false), @"3.txt")) return wrong(@"the VM for the kept files didn't start"), false;
    bool good = in_vm(@"mount -uw /", 20) && put(vm, [NSData dataWithContentsOfFile:at(@"kept.tar")], @SYSTEM "/kept.tar", @"644") && in_vm(@"echo 1 > " SYSTEM "/bake; sync; mount -ur /; sync", 40);
    end(vm_run);
    good = good && empty_disk(at(@"places.new"), 8ull << 30) && vm_start(environment(at(@"look.writes"), @[at(@"home.img"), at(@"places.new")], true), @"4.txt") && in_vm(@"grep baked /private/tmp/baked && sync", 20);
    end(vm_run);
    return good || (wrong(@"the disk with macOS's folders couldn't be made"), false);
}

static int make(void) {
    NSString *want = made_for();
    if ([[NSString stringWithContentsOfFile:at(@"made.txt") encoding:NSUTF8StringEncoding error:nil] isEqual:want] && there(at(@"tools.writes")) && there(at(@"places.img"))) return 0;
    struct statfs s;
    if (!statfs(full.fileSystemRepresentation, &s) && (double)s.f_bavail * s.f_bsize < 20e9) return wrong(@"these two disks need 1 GB, and 19 GB more have to stay free");
    signal(SIGTERM, stop), signal(SIGINT, stop);
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    step(@"1 of 3: single apps out of the full system start on Recovery's kernel. Its disk gets the tools for that, once");
    trust_all(@[beside(@"uvm-bind"), beside(@"uvm-session")], at(@"tools"));
    if (!tools()) return -1;
    step(@"2 of 3: a user, and the first look at five apps");
    if (!first_look()) return -1;
    step(@"3 of 3: a disk with macOS's folders");
    if (!places()) return -1;
    for (NSString *n in @[@"look.writes", @"home.img", @"kept.tar", @"agents.tar", @"LaunchAgents", @"jobs", @"jobs.tgz", @"launchd.plist"]) [NSFileManager.defaultManager removeItemAtPath:at(n) error:nil];
    if (rename(at(@"tools.new").fileSystemRepresentation, at(@"tools.writes").fileSystemRepresentation) || rename(at(@"places.new").fileSystemRepresentation, at(@"places.img").fileSystemRepresentation)) return -1;
    signal(SIGTERM, SIG_DFL), signal(SIGINT, SIG_DFL);
    return [want writeToFile:at(@"made.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil] ? 0 : -1;
}

int quick_ready(NSString *first, NSString *app) {
    full = full_folder(first, VERSION_OF), folder = [full stringByAppendingPathComponent:@"quick"];
    if ([app containsString:@"'"]) return wrong(@"this app's name can't be passed on");
    if (!there([full stringByAppendingPathComponent:@"base.img"])) return wrong(@"the full macOS 27.3.1 isn't there yet");
    if (make()) return -1;
    char dir[NEW_FOLDER];
    if (!new_folder(dir)) return -1;
    copies = @(dir);
    NSString *writes = [copies stringByAppendingPathComponent:@"writes"], *disk = [copies stringByAppendingPathComponent:@"places.img"];
    if (!copy(at(@"tools.writes"), writes) || !copy(at(@"places.img"), disk)) return quick_over(), wrong(@"the disks can't be copied");
    NSDictionary *env = environment(writes, @[disk], true);
    for (NSString *k in env) setenv(k.UTF8String, ((NSString *)env[k]).UTF8String, 1);
    setenv("UVM_SESSION_WAIT", TOOLS "/uvm-session in 501 tester /Volumes/layer-1/bin/uvm-window --wait 60", 1);
    /* macOS shows the apps of this disk image in /Applications, by a list that this start doesn't read. */
    setenv("UVM_START", [NSString stringWithFormat:@"export HOME=/Users/tester USER=tester LOGNAME=tester; cd /; a='%@'; [ -e \"$a\" ] || a=/System/Cryptexes/App/System/Applications/${a##*/}; (" TOOLS "/uvm-session in 501 tester \"$a\" > /private/tmp/s 2>&1; echo ended with $? >> /private/tmp/s) > /dev/null 2>&1 &", app].UTF8String, 1);
    return 0;
}

void quick_over(void) {
    if (copies) [NSFileManager.defaultManager removeItemAtPath:copies error:nil];
}

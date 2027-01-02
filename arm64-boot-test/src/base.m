#import "base.h"
#import "../old/fetch/old.h"
#import "releases.h"
#include "hidden.h"
#include "own.h"
#include "rules.h"
#include "use.h"
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

#define FOLDERS "/tmp/uvm-boot-test"

NSString *beside(NSString *name) {
    const char *helpers = getenv("UVM_HELPERS"); /* a program started from an app's own folder has its helpers elsewhere */
    if (helpers) return [@(helpers) stringByAppendingPathComponent:name];
    char path[4096], real[4096];
    uint32_t n = sizeof path;
    _NSGetExecutablePath(path, &n);
    return [@(realpath(path, real) ?: path).stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
}

int run_tool(NSArray<NSString *> *args, NSString **output) {
    NSTask *t = [NSTask new];
    NSPipe *p = output ? [NSPipe pipe] : nil;
    t.executableURL = [NSURL fileURLWithPath:args[0]];
    t.arguments = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
    if (p) t.standardOutput = p;
    if (![t launchAndReturnError:nil]) return -1;
    if (p) *output = [[NSString alloc] initWithData:[p.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
    [t waitUntilExit];
    return t.terminationStatus;
}

/* Firmware and drivers for real Macs, and libraries for drivers outside the kernel. */
static NSArray<NSString *> *not_needed(NSString *root) {
    NSMutableArray *out = [@[@"/System/DriverKit", @"/System/Library/Isp", @"/usr/standalone", @"/usr/share/firmware", @"/System/Library/DriverExtensions",
                             @"/System/Installation", @"/.fseventsd"] mutableCopy];
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil])
        if ([n hasPrefix:@"Install macOS "]) [out addObject:[@"/" stringByAppendingString:n]];
    /* By this folder macOS's programs tell that they run in recovery. A trial, until a start without it has been seen through. */
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[root stringByAppendingString:@"/System/Library/Extensions"] error:nil])
        if ([n hasPrefix:@"AGX"] || [n hasPrefix:@"AppleMobileDisp"] || [n hasPrefix:@"BCMWLAN"])
            [out addObject:[@"/System/Library/Extensions/" stringByAppendingString:n]];
    return out;
}

static NSString *write_file(NSString *name, NSData *data) {
    NSString *at = in_cache(name);
    return [data writeToFile:at atomically:YES] ? at : nil;
}

/* The jobs of recovery that a program with windows needs: signatures, settings, notes between programs, the window server and input,
 * fonts, copy and paste, sound, permissions. Recovery has about 240, and starting them all takes long. */
static NSString *kept_jobs = @"^com\\.apple\\.(MobileFileIntegrity|trustd|trustd\\.agent|cfprefsd\\..*|notifyd|distnoted\\..*|coreservicesd|lsd|"
                             "coreservices\\.launchservicesd|syslogd|WindowServer|hidd|fontd\\..*|FontWorker|pboard|runningboardd|tccd|tccd\\.system|secinitd|"
                             "containermanagerd|containermanagerd\\.system|ContainerMigrationService|displaypolicyd|diskarbitrationd|storagekitd|startupdiskhelper|diskmanagementd|securityd|securityd\\.system|secd|iconservices\\..*|cvmsServ|audio\\..*|"
                             "powerd|UserEventAgent-System|systemstatusd|configd|sandboxd|security\\.authhost|bsd\\.dirhelper|mDNSResponder.*|xpc\\.smd|pluginkit\\.pkd)$";

static int macos_of(NSString *root) { return [[NSDictionary dictionaryWithContentsOfFile:[root stringByAppendingString:@"/System/Library/CoreServices/SystemVersion.plist"]][@"ProductVersion"] intValue]; }

/* Kept translations of sandbox rules (guest/rules.c). UVM_RULES=0 or UVM_VMM_SECURE=1 makes a disk with Apple's library cache as it was. */
bool base_keeps_rules(void) { return strcmp(getenv("UVM_RULES") ?: "1", "0") && strcmp(getenv("UVM_VMM_SECURE") ?: "0", "1"); }

static NSDictionary *our_job(NSString *name, NSArray *args) {
    NSString *label = [@"com.github.uvm." stringByAppendingString:name];
    return @{@"Label": label, @"RunAtLoad": @YES, @"KeepAlive": @YES, @"POSIXSpawnType": @"Interactive",
             @"StandardErrorPath": [NSString stringWithFormat:@"/private/var/log/uvm-%@.log", name],
             @"ProgramArguments": [@[@"/usr/local/uvm/uvm-init"] arrayByAddingObjectsFromArray:args]};
}

/* For a VM whose process 1 becomes Apple's launchd. It takes its jobs from one list and from the folders, so both change. Our jobs relieve
 * our programs that run already. The two scripts would empty the RAM disk that is in use by then. */
static void change_jobs(NSMutableString *spec, NSString *root, NSString *helpers) {
    NSString *list = @"/System/Library/xpc/launchd.plist", *daemons = @"/System/Library/LaunchDaemons";
    NSMutableDictionary *all = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[root stringByAppendingString:list]] ?: [NSData data]
                                                                         options:NSPropertyListMutableContainers format:NULL error:nil];
    NSRegularExpression *keep = [NSRegularExpression regularExpressionWithPattern:kept_jobs options:0 error:nil];
    NSMutableString *facts = [NSMutableString string];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSString *section in all) {
        NSMutableDictionary *jobs = all[section];
        if (![jobs isKindOfClass:NSDictionary.class]) continue;
        for (NSString *path in jobs.allKeys) {
            NSMutableDictionary *j = jobs[path];
            if (![j isKindOfClass:NSDictionary.class] || !j[@"Label"]) continue;
            NSString *what = [NSString stringWithFormat:@"%@ %@", j[@"Label"], j[@"Program"] ?: [j[@"ProgramArguments"] componentsJoinedByString:@" "]];
            NSString *label = j[@"Label"];
            bool drop = ![keep firstMatchInString:label options:0 range:NSMakeRange(0, label.length)];
            /* fontd, which Safari's sandboxed page helper on macOS 11 can't draw a letter without */
            if ([label isEqual:@"com.apple.xtyped"] && macos_of(root) < 12) drop = false;
            [facts appendFormat:@"%@ %@%@\n", section, drop ? @"(off) " : @"", what];
            /* The system's log doesn't run, so what the window server has to say goes to a file. It runs as its own user, who may only write there. */
            if ([label isEqual:@"com.apple.WindowServer"]) {
                NSMutableDictionary *env = [NSMutableDictionary dictionaryWithDictionary:j[@"EnvironmentVariables"]];
                env[@"OS_ACTIVITY_DT_MODE"] = @"enable";
                j[@"EnvironmentVariables"] = env;
                j[@"StandardErrorPath"] = @"/private/tmp/window-server";
                /* Else it starts when the first program asks for it, and all else waits for it. */
                j[@"RunAtLoad"] = @YES;
                /* launchd reads this job from its own file and not from the list. */
                [spec appendFormat:@"file\t%@\t%@\t644\n", write_file(@"window-server.plist", [NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListXMLFormat_v1_0 options:0 error:nil]), path];
            }
            if (!drop) {
                [kept addObject:j[@"Program"] ?: [j[@"ProgramArguments"] firstObject] ?: @""];
                continue;
            }
            [spec appendFormat:@"drop\t%@\n", path];
            [jobs removeObjectForKey:path];
        }
    }
    NSDictionary *ours = @{@"agent": @[@"agent", @"--ready", @"7071", @"--take-over", @"/private/var/run/uvm-agent.sock", @"--layer-services"],
                           @"net": @[@"follow", @"net", @"en0"]};
    /* Recovery has the program but no job for it. It brings a program the wishes of the Dock and of others, such as "open a window" and "quit". */
    NSDictionary *events = @{@"Label": @"com.apple.coreservices.appleevents", @"MachServices": @{@"com.apple.coreservices.appleevents": @YES},
                             @"ProgramArguments": @[@"/System/Library/CoreServices/appleeventsd", @"--server"]};
    /* Apple's own name service, since programs with Network.framework (WebKit) ask it by XPC, which our small one doesn't speak. It takes the servers from configd, which
     * doesn't know the card that our program has set up, so a script tells it. Apple's jobs for the two are taken where the image has them. */
    NSDictionary *names = @{@"Label": @"com.apple.mDNSResponder.reloaded", @"ProgramArguments": @[@"/usr/sbin/mDNSResponder"], @"KeepAlive": @YES,
                            @"UserName": @"_mdnsresponder", @"GroupName": @"_mdnsresponder",
                            @"MachServices": @{@"com.apple.mDNSResponder": @YES, @"com.apple.dnssd.service": @YES, @"com.apple.mDNSResponder.control": @YES,
                                               @"com.apple.mDNSResponder.dnsproxy": @YES, @"com.apple.mDNSResponder.log_utility": @YES, @"com.apple.mrcs": @YES},
                            @"Sockets": @{@"Listeners": @{@"SockFamily": @"Unix", @"SockPathName": @"/var/run/mDNSResponder", @"SockPathMode": @0666}}};
    NSDictionary *names_helper = @{@"Label": @"com.apple.mDNSResponderHelper.reloaded", @"ProgramArguments": @[@"/usr/sbin/mDNSResponderHelper"],
                                   @"MachServices": @{@"com.apple.mDNSResponderHelper": @YES}};
    NSDictionary *tell = @{@"Label": @"com.github.uvm.tell-network", @"ProgramArguments": @[@"/bin/sh", @"/usr/local/uvm/tell-network.sh"], @"RunAtLoad": @YES};
    for (NSDictionary *j in @[our_job(@"agent", ours[@"agent"]), our_job(@"net", ours[@"net"]), events, names, names_helper, tell]) {
        if ([kept containsObject:j[@"ProgramArguments"][0]]) continue;
        NSString *to = [NSString stringWithFormat:@"%@/%@.plist", daemons, j[@"Label"]];
        all[@"LaunchDaemons"][to] = j;
        NSString *file = write_file([j[@"Label"] stringByAppendingString:@".plist"], [NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListXMLFormat_v1_0 options:0 error:nil]);
        [spec appendFormat:@"file\t%@\t%@\t644\n", file, to];
    }
    if (all) [spec appendFormat:@"file\t%@\t%@\t644\n", write_file(@"launchd.plist", [NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]), list];
    write_file(@"base-jobs.txt", [facts dataUsingEncoding:NSUTF8StringEncoding]);

    /* configd forgets the route and the name server that it finds when it starts. Where they're gone, both are the first address of the network, as with gvproxy and with
     * Apple's vmnet. It sets the route again itself once it knows. */
    NSString *network = @"i=0\nuntil set -- $(ifconfig en0 2> /dev/null | awk '/inet /{print $2, $4}') && [ -n \"$2\" ] || [ $i = 120 ]; do sleep 0.25; i=$((i + 1)); done\n"
                         "[ -n \"$2\" ] || exit 0\nmask=$(($2)) address=$1\nfour() { echo $(($1 >> 24 & 255)).$(($1 >> 16 & 255)).$(($1 >> 8 & 255)).$(($1 & 255)); }\n"
                         "IFS=.; set -- $address; unset IFS\nfirst=$(four $(((($1 << 24 | $2 << 16 | $3 << 8 | $4) & mask) + 1)))\n"
                         "router=$(route -n get default 2> /dev/null | awk '/gateway/{print $2}')\nnames=$(awk '/^nameserver/{printf \"%s \", $2}' /private/var/run/resolv.conf 2> /dev/null)\n"
                         "{\necho d.init\necho \"d.add Addresses * $address\"\necho \"d.add SubnetMasks * $(four $mask)\"\n"
                         "echo d.add InterfaceName en0\necho \"d.add Router ${router:-$first}\"\n"
                         "echo set State:/Network/Service/uvm/IPv4\necho d.init\necho \"d.add ServerAddresses * ${names:-$first}\"\n"
                         "echo set State:/Network/Service/uvm/DNS\n} | scutil\n";
    [spec appendFormat:@"file\t%@\t/usr/local/uvm/tell-network.sh\t755\n", write_file(@"tell-network.sh", [network dataUsingEncoding:NSUTF8StringEncoding])];
    NSString *template = @"/System/Library/Templates/Data";
    NSMutableData *folders = [NSMutableData data];
    NSDirectoryEnumerator *e = [NSFileManager.defaultManager enumeratorAtPath:[root stringByAppendingString:template]];
    for (NSString *p in e)
        if ([e.fileAttributes.fileType isEqual:NSFileTypeDirectory] && ![p hasPrefix:@"private/etc"]) [folders appendBytes:p.fileSystemRepresentation length:strlen(p.fileSystemRepresentation) + 1];
    [spec appendFormat:@"file\t%@\t/usr/local/uvm/folders\t644\n", write_file(@"folders", folders)];
    /* In recovery AppKit turns off what needs a Dock, such as the button that minimizes a window. uvm-window stands in for the Dock here.
     * Up to macOS 26 it stays as Apple has it: AppKit there would ask for Spotlight's library, which recovery lacks, and end the program.
     * And its windows would fade in and out over the guest's black screen, which looks black on the Mac. The Mac's own windows move instead. */
    NSDictionary *preferences = macos_of(root) < 27 ? @{@"NSAutomaticWindowAnimationsEnabled": @NO} : @{@"NSRunningInBaseSystem": @NO, @"NSAutomaticWindowAnimationsEnabled": @NO};
    [spec appendFormat:@"file\t%@\t/usr/local/uvm/preferences.plist\t644\n",
                       write_file(@"preferences.plist", [NSPropertyListSerialization dataWithPropertyList:preferences format:NSPropertyListXMLFormat_v1_0 options:0 error:nil])];
    /* On an A12Z, whose kernel starts macOS 11.0.1 and 11.2.3 here, the window server wants its pictures compressed. The virtual card can't do that. This is Apple's own switch. */
    if (macos_of(root) == 11)
        [spec appendFormat:@"file\t%@\t/usr/local/uvm/all-preferences.plist\t644\n",
                           write_file(@"all-preferences.plist", [NSPropertyListSerialization dataWithPropertyList:@{@"CAEnableFramebufferCompression": @NO, @"CAEnableIOSurfaceCompression": @NO} format:NSPropertyListXMLFormat_v1_0 options:0 error:nil])];
    /* Recovery has a script for it, whose shell starts others. */
    [spec appendFormat:@"file\t%@/uvm-task\t/usr/libexec/rc.temporaryDataVolume\t755\n", helpers];
    [spec appendFormat:@"file\t%@\t%@/private/etc/rc.cdrom.sh\t555\n", write_file(@"rc.cdrom.sh", [@"#!/bin/sh\nexit 0\n" dataUsingEncoding:NSUTF8StringEncoding]), template];
}

/* Recovery has only the pictures of the dark look, and a program that turns to the light one, as Web Browser does over a white page, crashes. This Mac's own files fill the gap,
 * from the first version with the same kind of buttons on; before that, the dark ones stand in for them. */
#define LOOKS @"/System/Library/CoreServices/SystemAppearance.bundle/Contents/Resources"
static NSString *light_look(NSString *root) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableString *s = [NSMutableString string];
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26)
        for (NSString *n in [files contentsOfDirectoryAtPath:LOOKS error:nil])
            if ([n hasSuffix:@".car"] && ![n containsString:@"Contrast"] && ![n containsString:@"Accessibility"] && ![files fileExistsAtPath:[NSString stringWithFormat:@"%@%@/%@", root, LOOKS, n]])
                [s appendFormat:@"file\t%@/%@\t%@/%@\t644\n", LOOKS, n, LOOKS, n], printf("the light look's %s comes from this Mac\n", n.UTF8String);
    NSDictionary *stand_in = @{@"Aqua.car": @"DarkAqua.car", @"VibrantLight.car": @"VibrantDark.car", @"FauxVibrantLight.car": @"FauxVibrantDark.car"};
    for (NSString *n in stand_in)
        if (![s containsString:[@"/" stringByAppendingString:n]] && [files fileExistsAtPath:[NSString stringWithFormat:@"%@%@/%@", root, LOOKS, stand_in[n]]] &&
            ![files fileExistsAtPath:[NSString stringWithFormat:@"%@%@/%@", root, LOOKS, n]])
            [s appendFormat:@"file\t%@%@/%@\t%@/%@\t644\n", root, LOOKS, stand_in[n], LOOKS, n], printf("the dark look stands in for %s\n", n.UTF8String);
    return s;
}

static NSString *tasks(NSString *root, NSString *helpers);
static NSString *spec_of(NSString *root, NSString *helpers) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"volume\tuvm\nsystem\tnone\nowner\troot\nprotected\tfolders\ntree\t%@\t/\tall\n", root];
    for (NSString *p in not_needed(root))
        if ([NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingString:p]]) [s appendFormat:@"drop\t%@\n", p];
    [s appendString:light_look(root)];
    [s appendFormat:@"file\t%@/sbin/launchd\t/sbin/launchd.apple\t755\n", root];
    [s appendFormat:@"file\t%@/uvm-init\t/sbin/launchd\t755\n", helpers];
    for (NSString *n in @[@"uvm-init", @"uvm-net"]) [s appendFormat:@"file\t%@/%@\t/usr/local/uvm/%@\t755\n", helpers, n, n];
    if (base_keeps_rules()) [s appendFormat:@"file\t%@/uvm-rules.dylib\t%s\t755\n", helpers, RULES_LIBRARY];
    [s appendString:tasks(root, helpers)];
    change_jobs(s, root, helpers);
    for (NSString *p in old_full_files()) [s appendFormat:@"file\t%@\t/%@\t%d\n", in_cache([@"full" stringByAppendingPathComponent:p]), p, [p containsString:@"/MacOS/"] ? 755 : 644];
    return s;
}

#define INIT_DATA @"/usr/libexec/init_data_protection" /* a link to seputil, which goes by the name it is called by */
/* What launchd runs once before its first service has a program of ours in its place, which can leave it out (guest/task.c). */
static NSString *tasks(NSString *root, NSString *helpers) {
    NSMutableString *s = [NSMutableString string];
    NSMutableArray *all = [@[@"/sbin/mount", @"/System/Library/PrivateFrameworks/MobileAccessoryUpdater.framework/Support/auearlyboot"] mutableCopy];
    for (NSString *at in @[@"/usr/libexec/init_featureflags", @"/usr/sbin/init_featureflags", @"/sbin/init_featureflags", @"/usr/libexec/cc_fips_test", @"/usr/sbin/BootCacheControl", @"/usr/libexec/aidearlyboot",
                           INIT_DATA]) [all addObject:at];
    for (NSString *at in all)
        if ([NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingString:at]])
            [s appendString:[at isEqual:INIT_DATA] ? @"link\t" INIT_DATA ".apple\tseputil\n" : [NSString stringWithFormat:@"file\t%@%@\t%@.apple\t755\n", root, at, at]],
                [s appendFormat:@"file\t%@/uvm-task\t%@\t755\n", helpers, at], printf("a task before launchd's services: %s\n", at.UTF8String);
    return s;
}

/* NAME.dmg from the encrypted NAME.dmg.aea. */
static int open_image(NSString *name, NSString *helpers) {
    NSString *open = in_cache([name stringByAppendingString:@".dmg"]), *sealed = [open stringByAppendingString:@".aea"], *key;
    if (!access(open.fileSystemRepresentation, R_OK)) return 0;
    if (run_tool(@[[helpers stringByAppendingPathComponent:@"uvm-base-key"], sealed], &key) || !key.length) return -1;
    key = [@"base64:" stringByAppendingString:[key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    if (run_tool(@[@"/usr/bin/aea", @"decrypt", @"-i", sealed, @"-o", open, @"-key-value", key], NULL)) {
        unlink(open.fileSystemRepresentation);
        return -1;
    }
    return unlink(sealed.fileSystemRepresentation);
}

static void close_image(NSString *at) {
    if (run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", at], NULL)) run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", @"-force", at], NULL);
}

/* Each program has places of its own, since several may run at once. */
NSString *temporary(NSString *name) { return [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"uvm-%d-%@", getpid(), name]]; }

static bool is_mounted(NSString *at) {
    struct statfs s;
    char real[4096];
    return realpath(at.fileSystemRepresentation, real) && !statfs(real, &s) && !strcmp(s.f_mntonname, real);
}

/* Whether NAME begins with the number of a program, after PREFIX, that is this one or runs no more. */
static bool left_over(NSString *name, NSString *prefix, bool other) {
    if (![name hasPrefix:prefix]) return false;
    int pid = [name substringFromIndex:prefix.length].intValue;
    return pid ? pid == getpid() || (kill(pid, 0) && errno == ESRCH) : other;
}

void base_clean(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *tmp = NSTemporaryDirectory();
    for (NSString *n in [files contentsOfDirectoryAtPath:tmp error:nil]) {
        /* Up to 0.0.47 the names had no number. */
        if (!left_over(n, @"uvm-", [@[@"uvm-base", @"uvm-own", @"uvm-system", @"uvm-safari", @"uvm-fit"] containsObject:n])) continue;
        NSString *at = [tmp stringByAppendingPathComponent:n];
        if (is_mounted(at)) close_image(at);
        if (!is_mounted(at)) [files removeItemAtPath:at error:nil];
    }
    NSString *all = @(getenv("UVM_FOLDERS") ?: FOLDERS);
    for (NSString *n in [files contentsOfDirectoryAtPath:all error:nil])
        if (left_over(n, @"", false)) [files removeItemAtPath:[all stringByAppendingPathComponent:n] error:nil];
    rmdir(all.fileSystemRepresentation);
}

bool new_folder(char *path) {
    /* A short place, since the name of a socket has room for 104 letters. In an experiment session only its own folder can be written. */
    const char *at = getenv("UVM_FOLDERS") ?: FOLDERS;
    mkdir(at, 0700);
    return snprintf(path, NEW_FOLDER, "%s/%d.XXXXXX", at, getpid()) < NEW_FOLDER && mkdtemp(path);
}

static NSString *mounted(NSString *image, NSString *name) {
    NSString *at = temporary(name);
    if (is_mounted(at)) close_image(at);
    [NSFileManager.defaultManager createDirectoryAtPath:at withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *kind = [image isEqual:@"base.img"] ? @[@"-imagekey", @"diskimage-class=CRawDiskImage"] : @[];
    if (run_tool([[@[@"/usr/bin/hdiutil", @"attach", @"-quiet", @"-nobrowse", @"-noverify", @"-readonly"] arrayByAddingObjectsFromArray:kind] arrayByAddingObjectsFromArray:@[@"-mountpoint", at, in_cache(image)]], NULL))
        return fprintf(stderr, "error: %s can't be opened\n", image.UTF8String), nil;
    char real[4096];
    return realpath(at.fileSystemRepresentation, real) ? @(real) : at;
}


int trust_all(NSArray<NSString *> *places, NSString *disk) {
    uint8_t *empty = calloc(1, 24);
    empty[0] = 1;
    blob list = {empty, 24};
    int n = 0;
    for (NSString *at in places)
        for (NSString *p in [@[@""] arrayByAddingObjectsFromArray:[NSFileManager.defaultManager enumeratorAtPath:at].allObjects ?: @[]]) @autoreleasepool {
            NSString *file = p.length ? [at stringByAppendingPathComponent:p] : at;
            struct stat st;
            if (lstat(file.fileSystemRepresentation, &st) || !S_ISREG(st.st_mode) || st.st_size < 4096) continue;
            NSData *d = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:nil];
            blob all = {(uint8_t *)d.bytes, d.length}, code = arm64_part(all), intel = intel_part(all);
            uint8_t hash[20];
            if (code.data && !code_hash(code, hash)) list = trust_add(list, hash), n++;
            if (intel.data && !code_hash(intel, hash)) list = trust_add(list, hash), n++;
            if (d.length && !cache_hash(all, hash)) list = trust_add(list, hash), n++;
        }
    [[NSData dataWithBytesNoCopy:list.data length:list.len] writeToFile:[disk stringByAppendingString:@".trust"] atomically:YES];
    return n;
}

NSString *own_file(void) {
    char path[4096], real[4096];
    uint32_t n = sizeof path;
    _NSGetExecutablePath(path, &n);
    return @(realpath(path, real) ?: path);
}

static NSString *facts_of(NSArray<NSString *> *files, NSString *more) {
    NSMutableString *all = [NSMutableString stringWithFormat:@"1 %@ %@\n", more, NSProcessInfo.processInfo.operatingSystemVersionString];
    struct stat s;
    for (NSString *f in files)
        if (stat(f.fileSystemRepresentation, &s)) [all appendFormat:@"%@ none\n", f];
        else [all appendFormat:@"%@ %lld %ld.%09ld %llu\n", f, (long long)s.st_size, (long)s.st_mtimespec.tv_sec, (long)s.st_mtimespec.tv_nsec, (unsigned long long)s.st_ino];
    return all;
}
static NSString *facts_file(NSString *name) { return in_cache([name stringByAppendingString:@"-facts.txt"]); }
bool as_before(NSString *name, NSArray<NSString *> *files, NSString *more) {
    return [[NSString stringWithContentsOfFile:facts_file(name) encoding:NSUTF8StringEncoding error:nil] isEqual:facts_of(files, more)];
}
void remember(NSString *name, NSArray<NSString *> *files, NSString *more) { [facts_of(files, more) writeToFile:facts_file(name) atomically:YES encoding:NSUTF8StringEncoding error:nil]; }

static int base_make(NSString *helpers);
/* The program that writes disks. Here its sources are Apple's compressed images, which its many readers only get in each other's way on: one is a second quicker. */
static NSString *hostfs(NSString *helpers) {
    setenv("HOSTFS_WALKERS", "1", 0);
    return [helpers stringByAppendingPathComponent:@"hostfs"];
}
/* Free space on the disk, in MB, for a VM that keeps its writes (WRITES). None otherwise: nobody else can use it. */
static int room(void) { return MAX(0, MIN(atoi(getenv("ROOM") ?: "0"), 1 << 20)); }
int base_prepare(NSString *helpers) {
    NSMutableArray *files = [@[own_file()] mutableCopy];
    for (NSString *n in @[@"uvm-init", @"uvm-net", @"uvm-task", @"uvm-window", @"uvm-draw", @"uvm-where", @"uvm-ahead", @"uvm-any", @"uvm-bar.dylib", @"uvm-rules.dylib", @"uvm-remote", @"hostfs"]) [files addObject:[helpers stringByAppendingPathComponent:n]];
    for (NSString *n in @[@"base.img", @"base-trust.raw", @"base-volume.txt", @"base-recipe.txt"]) [files addObject:in_cache(n)];
    NSString *how = [NSString stringWithFormat:@"%s%s", base_keeps_rules() ? "rules" : "", room() ? [NSString stringWithFormat:@" room %d", room()].UTF8String : ""];
    if (as_before(@"base", files, how)) return 0;
    int bad = base_make(helpers);
    if (!bad) remember(@"base", files, how);
    return bad;
}

/* The kernel's list of trusted programs: Apple's and ours. It's quick to make, so new programs of ours in the layer don't cost a new disk. */
static int trust_make(NSString *helpers) {
    blob list = map_file(@"base-trustcache.raw");
    for (NSString *n in @[@"uvm-init", @"uvm-net", @"uvm-task", @"uvm-window", @"uvm-draw", @"uvm-where", @"uvm-ahead", @"uvm-any", @"uvm-bar.dylib", @"uvm-rules.dylib", @"uvm-remote"]) {
        NSData *code = [NSData dataWithContentsOfFile:[helpers stringByAppendingPathComponent:n]];
        uint8_t hash[20];
        if (!code && [n isEqual:@"uvm-remote"]) continue; /* only the test app has it */
        if (!code || code_hash((blob){(uint8_t *)code.bytes, code.length}, hash)) return fprintf(stderr, "error: %s isn't a signed program\n", n.UTF8String), -1;
        list = trust_add(list, hash);
        if (!list.data) return fprintf(stderr, "error: the base's trust cache can't be read\n"), -1;
    }
    blob changed = map_file(@"base-changed.raw");
    for (size_t at = 0; at + 20 <= changed.len; at += 20) list = trust_add(list, changed.data + at);
    return [[NSData dataWithBytesNoCopy:list.data length:list.len] writeToFile:in_cache(@"base-trust.raw") atomically:YES] ? 0 : -1;
}

/* What the library caches on the new disk have changed, see rules.h. */
static int cache_changes(void) {
    if (!strcmp(getenv("UVM_VMM_SECURE") ?: "0", "1")) return base_keeps_rules() ? CHANGE_RULES : 0;
    return (base_keeps_rules() ? CHANGE_RULES : 0) | CHANGE_ORDER | (old_full_files().count ? CHANGE_SHADERS : 0);
}

static int change_caches(NSString *disk) {
    unlink(in_cache(@"base-changed.raw").fileSystemRepresentation);
    if (!cache_changes()) return 0;
    int fd = open(disk.fileSystemRepresentation, O_RDWR | O_CLOEXEC);
    struct stat s;
    uint8_t *all = fd < 0 || fstat(fd, &s) ? MAP_FAILED : mmap(NULL, (size_t)s.st_size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), hashes[8][20];
    if (fd >= 0) close(fd);
    if (all == MAP_FAILED) return -1;
    int n = caches_change(all, (size_t)s.st_size, cache_changes(), hashes, 8);
    munmap(all, (size_t)s.st_size);
    printf("library caches: %d changed\n", n);
    return n < 0 || (n && ![[NSData dataWithBytes:hashes length:20 * (size_t)n] writeToFile:in_cache(@"base-changed.raw") atomically:YES]) ? -1 : 0;
}

/* What macOS 11's disk has from the full system is signed by Apple, but not in recovery's list. */
static int trust_full(void) {
    NSMutableData *all = [([NSData dataWithContentsOfFile:in_cache(@"base-changed.raw")] ?: [NSData data]) mutableCopy];
    for (NSString *p in old_full_files()) {
        NSData *d = [NSData dataWithContentsOfFile:in_cache([@"full" stringByAppendingPathComponent:p]) options:NSDataReadingMappedIfSafe error:nil];
        blob code = {(uint8_t *)d.bytes, d.length}, part = arm64_part(code);
        uint8_t hash[20];
        if ((part.data && !code_hash(part, hash)) || !cache_hash(code, hash)) [all appendBytes:hash length:20];
    }
    return !all.length || [all writeToFile:in_cache(@"base-changed.raw") atomically:YES] ? 0 : -1;
}

/* The apps that this recovery holds, one in each line: "app", "own screen" for those that recovery itself opens, or "part" for the rest, then name, folder and program. */
#define APPS_FILE @"apps-1.txt"
#define OWN_SCREENS @"/System/Installation/CDIS"
static void apps_note(NSString *root) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableString *all = [NSMutableString string];
    NSDictionary *kinds = @{@"/System/Applications": @"app", @"/System/Applications/Utilities": @"app", @"/Applications": @"app", @"/Applications/Utilities": @"app", @"/System/Library/CoreServices/Applications": @"app",
                            OWN_SCREENS: @"own screen", @"/System/Library/CoreServices": @"part"};
    for (NSString *at in [kinds.allKeys sortedArrayUsingSelector:@selector(compare:)])
        for (NSString *n in [[files contentsOfDirectoryAtPath:[root stringByAppendingString:at] error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *app = [at stringByAppendingPathComponent:n], *here = [root stringByAppendingString:app];
            NSDictionary *info = [n hasSuffix:@".app"] ? [NSDictionary dictionaryWithContentsOfFile:[here stringByAppendingString:@"/Contents/Info.plist"]] : nil;
            NSString *program = info[@"CFBundleExecutable"];
            if (!program || [app containsString:@"\t"] || [program containsString:@"\t"]) continue;
            bool hidden_one = [info[@"LSUIElement"] boolValue] || [info[@"LSBackgroundOnly"] boolValue] || [info[@"NSBGOnly"] boolValue];
            if (hidden_one && [kinds[at] isEqual:@"part"]) continue;
            [all appendFormat:@"%@\t%@\t%@\t%@\n", kinds[at], n.stringByDeletingPathExtension, app, [app stringByAppendingFormat:@"/Contents/MacOS/%@", program]];
        }
    write_file(APPS_FILE, [all dataUsingEncoding:NSUTF8StringEncoding]);
}

NSArray<NSArray<NSString *> *> *base_apps(NSString *helpers) {
    if (access(in_cache(APPS_FILE).fileSystemRepresentation, R_OK)) {
        bool whole = !access(in_cache(@"base.dmg").fileSystemRepresentation, R_OK);
        NSString *at = mounted(whole ? @"base.dmg" : @"base.img", @"base");
        if (at) apps_note(at), close_image(at);
    }
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *l in [[NSString stringWithContentsOfFile:in_cache(APPS_FILE) encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
        NSArray *w = [l componentsSeparatedByString:@"\t"];
        if (w.count == 4) [all addObject:w];
    }
    return all;
}

/* The system disk leaves recovery's own screens out, since programs tell by their folder that they run in recovery. This brings them on a disk of their own, at /Volumes/recovery-screens. */
int screens_prepare(NSString *helpers) {
    static NSString *const name = @"recovery-screens";
    if (!access(in_cache([name stringByAppendingString:@".img"]).fileSystemRepresentation, R_OK)) return 0;
    if (fetch_base() || open_image(@"base", helpers)) return fprintf(stderr, "error: Apple's recovery system couldn't be fetched\n"), -1;
    NSString *at = mounted(@"base.dmg", @"base");
    if (!at) return -1;
    int bad = make_layer_image(name, @"{\"order\": 20}\n", [NSString stringWithFormat:@"tree\t%@%@\t/\tall\n", at, OWN_SCREENS], helpers);
    close_image(at);
    return bad;
}

NSString *screens_place(NSString *path) {
    return [path hasPrefix:OWN_SCREENS] ? [@"/Volumes/recovery-screens" stringByAppendingString:[path substringFromIndex:OWN_SCREENS.length]] : nil;
}

static int base_make(NSString *helpers) {
    NSString *disk = in_cache(@"base.img"), *spec = in_cache(@"base-spec.txt"), *made = nil;
    /* A higher number whenever this file writes something else to the disk. */
    NSMutableString *recipe = [[@"25 " stringByAppendingString:kept_jobs] mutableCopy];
    [recipe appendFormat:@" %@", NSProcessInfo.processInfo.operatingSystemVersionString];
    for (NSString *n in [@[@"uvm-init", @"uvm-net", @"uvm-task"] arrayByAddingObjectsFromArray:base_keeps_rules() ? @[@"uvm-rules.dylib"] : @[]]) {
        NSData *d = [NSData dataWithContentsOfFile:[helpers stringByAppendingPathComponent:n]];
        uint64_t sum = 14695981039346656037ull;
        for (NSUInteger i = 0; i < d.length; i++) sum = (sum ^ ((const uint8_t *)d.bytes)[i]) * 1099511628211ull;
        [recipe appendFormat:@" %llx", sum];
    }
    if (cache_changes() & CHANGE_ORDER) [recipe appendString:@" order"];
    if (cache_changes() & CHANGE_SHADERS) [recipe appendString:@" shaders"];
    if (old_full_files().count) [recipe appendFormat:@" graphics %@", release_drivers(release_named(@(getenv("UVM_MACOS") ?: "")))];
    if (room()) [recipe appendFormat:@" room %d", room()];
    if ([[NSString stringWithContentsOfFile:in_cache(@"base-recipe.txt") encoding:NSUTF8StringEncoding error:nil] isEqual:recipe] && !access(disk.fileSystemRepresentation, R_OK)) return trust_make(helpers);
    if (fetch_base() || open_image(@"base", helpers)) return fprintf(stderr, "error: Apple's recovery system couldn't be fetched\n"), -1;
    NSString *at = mounted(@"base.dmg", @"base");
    if (!at) return -1;
    for (NSString *dir in @[@"/System/Applications", @"/System/Applications/Utilities"])
        for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[at stringByAppendingString:dir] error:nil]) {
            NSString *rights;
            if (![n hasSuffix:@".app"]) continue;
            run_tool(@[@"/usr/bin/codesign", @"-d", @"--xml", @"--entitlements", @"-", [NSString stringWithFormat:@"%@%@/%@", at, dir, n]], &rights);
            printf("app %s/%s, %s\n", dir.UTF8String, n.UTF8String, [rights containsString:@"com.apple.security.app-sandbox"] ? "in a sandbox" : "no sandbox");
        }
    apps_note(at);
    [[NSString stringWithFormat:room() ? @"room\t%d\n%@" : @"%2$@", room(), spec_of(at, helpers)] writeToFile:spec atomically:YES encoding:NSUTF8StringEncoding error:nil];
    /* A VM may still run from the disk that this one replaces. */
    NSString *fresh = [disk stringByAppendingString:@".new"];
    int bad = run_tool(@[hostfs(helpers), @"image", spec, fresh], &made);
    close_image(at);
    NSDictionary *facts = made ? [NSJSONSerialization JSONObjectWithData:[made dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    if (bad || !facts[@"volume"] || change_caches(fresh) || rename(fresh.fileSystemRepresentation, disk.fileSystemRepresentation) || trust_full() || trust_make(helpers)) return fprintf(stderr, "error: the base disk couldn't be made\n"), -1;
    printf("base %s", made.UTF8String);
    printf("%.1f MB downloaded by this step\n", (double)fetched_bytes() / 1e6);
    BOOL ok = [facts[@"volume"] writeToFile:in_cache(@"base-volume.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil] &&
              [recipe writeToFile:in_cache(@"base-recipe.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return ok ? 0 : -1;
}

int make_layer_image(NSString *name, NSString *about, NSString *spec, NSString *helpers) {
    NSString *file = in_cache([name stringByAppendingString:@".img"]), *part = [file stringByAppendingString:@".part"], *made;
    NSString *json = write_file([name stringByAppendingString:@"-layer.json"], [about dataUsingEncoding:NSUTF8StringEncoding]);
    spec = [NSString stringWithFormat:@"volume\t%@\nsystem\tnone\nowner\troot\nprotected\tfolders\n%@file\t%@\t/uvm-layer.json\t644\n", name, spec, json];
    spec = write_file([name stringByAppendingString:@"-spec.txt"], [spec dataUsingEncoding:NSUTF8StringEncoding]);
    NSString *wrong = in_cache([name stringByAppendingString:@"-error.txt"]);
    if (run_tool(@[@"/bin/sh", @"-c", @"w=$1; shift; \"$@\" 2> \"$w\"; n=$?; cat \"$w\" >&2; exit $n", @"sh", wrong, hostfs(helpers), @"image", spec, part], &made)) return -1;
    printf("%s %s", name.UTF8String, made.UTF8String);
    return rename(part.fileSystemRepresentation, file.fileSystemRepresentation);
}

/* Two things that the full system's libraries look for in places where recovery has something else: fonts, which recovery keeps one folder further down, and the folders of
 * the frameworks that recovery lacks. A program that asks for its framework's version finds nothing otherwise, and Safari ends. Recovery's own folders stay as they are: Apple
 * keeps only what recovery lacks in the other place, and QuartzCore there has one file without the rest, with which the window server ends.
 * Safari also reads in which order to offer ways to share, a file that Apple keeps in neither place. Ours is empty.
 * Programs that count as running outside recovery end without the private symbols, which are in neither place too: those come from this Mac. The public ones
 * stay recovery's, though it has only some: this Mac's were in their place until 0.0.42, and Safari ends when a symbol that is newer than the Mac's macOS is missing. */
static int fit_prepare(NSString *helpers) {
    static const char *version = "6";
    NSString *recipe = in_cache(@"fit-recipe.txt"), *fonts = @"/System/Library/Fonts";
    unlink(in_cache(@"glyphs.img").fileSystemRepresentation);
    if ([[NSString stringWithContentsOfFile:recipe encoding:NSUTF8StringEncoding error:nil] isEqual:@(version)]) return 0;
    if (fetch_base() || open_image(@"base", helpers)) return fprintf(stderr, "error: Apple's recovery system couldn't be fetched\n"), -1;
    NSString *base = mounted(@"base.dmg", @"base"), *system = base ? mounted(@"system.img", @"system") : nil;
    if (!system) return -1;
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableString *spec = [NSMutableString stringWithFormat:@"tree\t%@%@\t/\tall\n", base, fonts];
    for (NSString *n in [files contentsOfDirectoryAtPath:[base stringByAppendingFormat:@"%@/Base", fonts] error:nil]) [spec appendFormat:@"link\t/%@\tBase/%@\n", n, n];
    int bad = make_layer_image(@"fonts", @"{\"order\": 13, \"mount\": \"/System/Library/Fonts\"}\n", spec, helpers), order = 14;
    for (NSString *kind in @[@"Frameworks", @"PrivateFrameworks"]) {
        NSString *at = [@"/System/Library/" stringByAppendingString:kind];
        spec = [NSMutableString stringWithFormat:@"tree\t%@%@\t/\tall\n", base, at];
        for (NSString *n in [files contentsOfDirectoryAtPath:[system stringByAppendingString:at] error:nil]) {
            if (![files fileExistsAtPath:[NSString stringWithFormat:@"%@%@/%@", base, at, n]]) [spec appendFormat:@"link\t/%@\t/System/Cryptexes/OS%@/%@\n", n, at, n];
        }
        NSString *share = @"ShareKit.framework/Versions/A/Resources";
        if (order == 15 && ![files fileExistsAtPath:[base stringByAppendingFormat:@"%@/ShareKit.framework", at]] && ![files fileExistsAtPath:[system stringByAppendingFormat:@"%@/ShareKit.framework", at]])
            for (NSString *n in @[@"link\t/ShareKit.framework/Resources\tVersions/Current/Resources\n", @"link\t/ShareKit.framework/Versions/Current\tA\n", @"Info", @"SHKServicesOrder"])
                [spec appendString:[n hasPrefix:@"link"] ? n : [NSString stringWithFormat:@"file\t%@\t/%@/%@.plist\t644\n", write_file([@"share-" stringByAppendingString:n],
                                   [NSPropertyListSerialization dataWithPropertyList:[n isEqual:@"Info"] ? @{@"CFBundleIdentifier": @"com.apple.ShareKit", @"CFBundlePackageType": @"FMWK"} : @{}
                                                                              format:NSPropertyListXMLFormat_v1_0 options:0 error:nil]), share, n]];
        NSString *glyphs = @"SFSymbols.framework/Versions/A/Resources/CoreGlyphsPrivate.bundle", *ours = [at stringByAppendingFormat:@"/%@", glyphs];
        if (order == 15 && [files fileExistsAtPath:ours] && ![files fileExistsAtPath:[base stringByAppendingFormat:@"%@/%@", at, glyphs]]) [spec appendFormat:@"tree\t%@\t/%@\tall\n", ours, glyphs];
        bad = bad || make_layer_image(kind.lowercaseString, [NSString stringWithFormat:@"{\"order\": %d, \"mount\": \"%@\"}\n", order++, at], spec, helpers);
    }
    for (NSString *kind in bad ? @[] : @[@"Fonts", @"Frameworks", @"PrivateFrameworks"]) {
        NSString *disk = mounted([kind.lowercaseString stringByAppendingString:@".img"], @"fit");
        bad = bad || !disk || hidden([base stringByAppendingFormat:@"/System/Library/%@", kind].fileSystemRepresentation, disk.fileSystemRepresentation);
        close_image(disk);
    }
    close_image(system);
    close_image(base);
    if (bad) return fprintf(stderr, "error: the disks with fonts and frameworks couldn't be made\n"), -1;
    return [@(version) writeToFile:recipe atomically:YES encoding:NSUTF8StringEncoding error:nil] ? 0 : -1;
}

/* Rosetta's disk takes 11 GB and only a session uses it, so it goes when none does. The next one makes it anew. */
void rosetta_clean(void) {
    const char *disk = in_cache(@"rosetta.img").fileSystemRepresentation;
    if (access(disk, F_OK) || use_open(&disk, 1)) return;
    unlink(in_cache(@"rosetta-recipe.txt").fileSystemRepresentation);
    unlink(disk);
}

/* For a session: Rosetta, if this Mac has it, on a disk of its own. Its own files, the part for Intel of dyld and of a few small tools, and the library cache for Intel programs. */
int rosetta_parts(NSString *helpers) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *recipe = in_cache(@"rosetta-recipe.txt"), *version = [@"1 " stringByAppendingString:NSProcessInfo.processInfo.operatingSystemVersionString], *own = @"/Library/Apple/usr/libexec/oah";
    if (![files fileExistsAtPath:own]) return printf("this Mac doesn't have Rosetta\n"), -1;
    if ([[NSString stringWithContentsOfFile:recipe encoding:NSUTF8StringEncoding error:nil] isEqual:version]) return access(in_cache(@"rosetta.img").fileSystemRepresentation, R_OK);
    struct statfs space;
    if (!statfs(cache_dir().fileSystemRepresentation, &space) && (uint64_t)space.f_bavail * space.f_bsize < 15ull << 30) return printf("Rosetta is left out, since it needs more free space\n"), -1;
    NSMutableString *spec = [NSMutableString string], *seen = [NSMutableString string];
    NSMutableArray<NSString *> *taken = [NSMutableArray array];
    void (^take)(NSString *) = ^(NSString *at) {
        BOOL folder = NO;
        if ([taken containsObject:at] || ![files isReadableFileAtPath:at] || ![files fileExistsAtPath:at isDirectory:&folder]) return;
        [spec appendFormat:folder ? @"tree\t%@\t%@\tall\n" : @"file\t%@\t%@\n", at, at];
        [taken addObject:at];
    };
    for (NSString *at in @[own, @"/Library/Apple/usr/share/rosetta", @"/Library/Apple/usr/lib", @"/usr/libexec/rosetta", @"/usr/libexec/oah", @"/usr/lib/dyld", @"/bin/ls", @"/bin/bash", @"/usr/bin/arch", @"/usr/bin/uname",
                           @"/usr/bin/file", @"/usr/bin/openssl"]) take(at);
    for (NSString *at in @[@"/Library/Apple/System/Library/LaunchDaemons", @"/System/Library/LaunchDaemons", @"/usr/libexec", @"/usr/lib"])
        for (NSString *n in [files contentsOfDirectoryAtPath:at error:nil])
            if ([n.lowercaseString containsString:@"oah"] || [n.lowercaseString containsString:@"rosetta"]) take([at stringByAppendingPathComponent:n]);
    NSMutableArray<NSString *> *caches = [@[@"/System/Library/dyld"] mutableCopy];
    for (NSString *n in [files contentsOfDirectoryAtPath:@"/System/Cryptexes" error:nil]) {
        [seen appendFormat:@"/System/Cryptexes/%@\n", n];
        [caches addObject:[NSString stringWithFormat:@"/System/Cryptexes/%@/System/Library/dyld", n]];
    }
    for (NSString *at in caches)
        for (NSString *n in [files contentsOfDirectoryAtPath:at error:nil]) {
            [seen appendFormat:@"%@/%@\n", at, n];
            if (([n containsString:@"x86_64"] || [n hasPrefix:@"aot"]) && ![n hasSuffix:@".map"] && ![n hasSuffix:@".symbols"]) take([at stringByAppendingPathComponent:n]);
        }
    for (NSString *n in [files enumeratorAtPath:@"/Library/Apple/usr"]) [seen appendFormat:@"/Library/Apple/usr/%@\n", n];
    [spec appendFormat:@"file\t%@\t/rosetta.txt\t644\n", write_file(@"rosetta-seen.txt", [seen dataUsingEncoding:NSUTF8StringEncoding])];
    printf("Rosetta: %lu places, with %d programs\n", (unsigned long)taken.count, trust_all(taken, in_cache(@"rosetta.img")));
    return make_layer_image(@"rosetta", @"{\"order\": 91}\n", spec, helpers) || ![version writeToFile:recipe atomically:YES encoding:NSUTF8StringEncoding error:nil] ? -1 : 0;
}

/* Safari needs the full system's libraries, which recovery's lack. The layers bring them and all else that the full system has in
 * these places, so that the base and its start stay as they are. */
int safari_prepare(NSString *helpers) {
    static const char *version = "2";
    NSString *recipe = in_cache(@"safari-recipe.txt");
    if ([[NSString stringWithContentsOfFile:recipe encoding:NSUTF8StringEncoding error:nil] isEqual:@(version)]) return fit_prepare(helpers);
    struct statfs space;
    if (!statfs(cache_dir().fileSystemRepresentation, &space) && (uint64_t)space.f_bavail * space.f_bsize < 20ull << 30)
        return fprintf(stderr, "error: Safari needs 20 GB of free space while its disks are made\n"), -1;
    if (fetch_safari() || open_image(@"system", helpers)) return fprintf(stderr, "error: Safari's parts couldn't be fetched\n"), -1;
    blob both = trust_merge(map_file(@"system-trustcache.raw"), map_file(@"safari-trustcache.raw"));
    if (!both.data) return fprintf(stderr, "error: Safari's trust caches can't be read\n"), -1;
    [[NSData dataWithBytesNoCopy:both.data length:both.len] writeToFile:in_cache(@"system.img.trust") atomically:YES];
    NSString *system = mounted(@"system.dmg", @"system"), *app = system ? mounted(@"safari.dmg", @"safari") : nil;
    if (!app) return -1;
    NSString *libraries = @"/System/Library/dyld", *from = [system stringByAppendingString:libraries];
    NSMutableString *spec = [NSMutableString stringWithFormat:@"tree\t%@\t/\tall\n", from];
    int kept = 0;
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:from error:nil]) {
        bool keep = [n hasPrefix:@"dyld_shared_cache_arm64e"] && ![n hasSuffix:@".map"] && ![n hasSuffix:@".symbols"];
        kept += keep;
        if (!keep) [spec appendFormat:@"drop\t/%@\n", n];
    }
    int bad = !kept || make_layer_image(@"libraries", @"{\"order\": 10, \"mount\": \"/System/Library/dyld\", \"libraries\": true}\n", spec, helpers) ||
              make_layer_image(@"system", @"{\"order\": 11, \"mount\": \"/System/Cryptexes/OS\"}\n",
                               [NSString stringWithFormat:@"tree\t%@\t/\tall\ndrop\t%@\ndrop\t/.fseventsd\n", system, libraries], helpers) ||
              make_layer_image(@"safari", @"{\"order\": 12, \"mount\": \"/System/Cryptexes/App\"}\n", [NSString stringWithFormat:@"tree\t%@\t/\tall\ndrop\t/.fseventsd\n", app], helpers);
    close_image(app);
    close_image(system);
    if (bad) return fprintf(stderr, "error: Safari's disks couldn't be made (%d library files)\n", kept), -1;
    unlink(in_cache(@"system.dmg").fileSystemRepresentation);
    printf("%.1f MB downloaded by this step\n", (double)fetched_bytes() / 1e6);
    return [@(version) writeToFile:recipe atomically:YES encoding:NSUTF8StringEncoding error:nil] ? fit_prepare(helpers) : -1;
}

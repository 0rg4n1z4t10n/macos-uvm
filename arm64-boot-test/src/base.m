#import "base.h"
#include "own.h"
#include <mach-o/dyld.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

#define FOLDERS "/tmp/uvm-boot-test"

NSString *beside(NSString *name) {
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
                             @"/Install macOS 27 Golden Gate.app", @"/System/Installation", @"/.fseventsd"] mutableCopy];
    for (NSString *n in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[root stringByAppendingString:@"/System/Library/Extensions"] error:nil])
        if ([n hasPrefix:@"AGX"] || [n hasPrefix:@"AppleMobileDisp"] || [n hasPrefix:@"BCMWLAN"])
            [out addObject:[@"/System/Library/Extensions/" stringByAppendingString:n]];
    return out;
}

static NSString *write_file(NSString *name, NSData *data) {
    NSString *at = in_cache(name);
    return [data writeToFile:at atomically:YES] ? at : nil;
}

/* The jobs of recovery that a program with windows needs: signatures, settings, accounts, notes between programs, the window server and input,
 * fonts, copy and paste, sound, permissions. Recovery has about 240, and starting them all takes long. */
static NSString *kept_jobs = @"^com\\.apple\\.(MobileFileIntegrity|trustd|trustd\\.agent|cfprefsd\\..*|opendirectoryd|notifyd|distnoted\\..*|coreservicesd|lsd|"
                             "coreservices\\.launchservicesd|logd|syslogd|WindowServer|hidd|fontd\\..*|FontWorker|pboard|runningboardd|tccd|tccd\\.system|secinitd|"
                             "containermanagerd|containermanagerd\\.system|displaypolicyd|DiskArbitration\\.diskarbitrationd|securityd|securityd\\.system|secd|iconservices\\..*|cvmsServ|audio\\..*|"
                             "powerd|UserEventAgent-System|systemstatusd|configd|sandboxd|security\\.authhost|bsd\\.dirhelper|xpc\\.smd|pluginkit\\.pkd)$";

static NSDictionary *our_job(NSString *name, NSArray *args) {
    NSString *label = [@"com.github.uvm." stringByAppendingString:name];
    return @{@"Label": label, @"RunAtLoad": @YES, @"KeepAlive": @YES, @"POSIXSpawnType": @"Interactive",
             @"StandardErrorPath": [NSString stringWithFormat:@"/private/var/log/uvm-%@.log", name],
             @"ProgramArguments": [@[@"/usr/local/uvm/uvm-init"] arrayByAddingObjectsFromArray:args]};
}

/* For a VM whose process 1 becomes Apple's launchd. It takes its jobs from one list and from the folders, so both change. Our jobs relieve
 * our programs that run already. The two scripts would empty the RAM disk that is in use by then. */
static void change_jobs(NSMutableString *spec, NSString *root) {
    NSString *list = @"/System/Library/xpc/launchd.plist", *daemons = @"/System/Library/LaunchDaemons";
    NSMutableDictionary *all = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[root stringByAppendingString:list]] ?: [NSData data]
                                                                         options:NSPropertyListMutableContainers format:NULL error:nil];
    NSRegularExpression *keep = [NSRegularExpression regularExpressionWithPattern:kept_jobs options:0 error:nil];
    NSMutableString *facts = [NSMutableString string];
    for (NSString *section in all) {
        NSMutableDictionary *jobs = all[section];
        if (![jobs isKindOfClass:NSDictionary.class]) continue;
        for (NSString *path in jobs.allKeys) {
            NSDictionary *j = jobs[path];
            if (![j isKindOfClass:NSDictionary.class] || !j[@"Label"]) continue;
            NSString *what = [NSString stringWithFormat:@"%@ %@", j[@"Label"], j[@"Program"] ?: [j[@"ProgramArguments"] componentsJoinedByString:@" "]];
            NSString *label = j[@"Label"];
            bool drop = ![keep firstMatchInString:label options:0 range:NSMakeRange(0, label.length)];
            [facts appendFormat:@"%@ %@%@\n", section, drop ? @"(off) " : @"", what];
            if (!drop) continue;
            [spec appendFormat:@"drop\t%@\n", path];
            [jobs removeObjectForKey:path];
        }
    }
    NSDictionary *ours = @{@"agent": @[@"agent", @"--ready", @"7071", @"--take-over", @"/private/var/run/uvm-agent.sock", @"--layer-services"],
                           @"net": @[@"follow", @"net"], @"dns": @[@"follow", @"dns"]};
    for (NSString *n in @[@"agent", @"dns", @"net"]) {
        NSDictionary *j = our_job(n, ours[n]);
        NSString *to = [NSString stringWithFormat:@"%@/%@.plist", daemons, j[@"Label"]];
        all[@"LaunchDaemons"][to] = j;
        NSString *file = write_file([j[@"Label"] stringByAppendingString:@".plist"], [NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListXMLFormat_v1_0 options:0 error:nil]);
        [spec appendFormat:@"file\t%@\t%@\t644\n", file, to];
    }
    if (all) [spec appendFormat:@"file\t%@\t%@\t644\n", write_file(@"launchd.plist", [NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]), list];
    write_file(@"base-jobs.txt", [facts dataUsingEncoding:NSUTF8StringEncoding]);

    NSString *template = @"/System/Library/Templates/Data";
    NSMutableData *folders = [NSMutableData data];
    NSDirectoryEnumerator *e = [NSFileManager.defaultManager enumeratorAtPath:[root stringByAppendingString:template]];
    for (NSString *p in e)
        if ([e.fileAttributes.fileType isEqual:NSFileTypeDirectory] && ![p hasPrefix:@"private/etc"]) [folders appendBytes:p.fileSystemRepresentation length:strlen(p.fileSystemRepresentation) + 1];
    [spec appendFormat:@"file\t%@\t/usr/local/uvm/folders\t644\n", write_file(@"folders", folders)];
    NSString *data = @"#!/bin/sh\ncd /System/Volumes/Data && xargs -0 mkdir -p < /usr/local/uvm/folders\n"
                      "mkdir -p private/var/root/Library/Keychains private/var/root/Library/Containers private/var/db/mds\nchmod 1777 private/var/db/mds\nexit 0\n";
    [spec appendFormat:@"file\t%@\t/usr/libexec/rc.temporaryDataVolume.sh\t755\n", write_file(@"datavolume.sh", [data dataUsingEncoding:NSUTF8StringEncoding])];
    [spec appendFormat:@"file\t%@\t%@/private/etc/rc.cdrom.sh\t555\n", write_file(@"rc.cdrom.sh", [@"#!/bin/sh\nexit 0\n" dataUsingEncoding:NSUTF8StringEncoding]), template];
}

static NSString *spec_of(NSString *root, NSString *helpers) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"volume\tuvm\nowner\troot\ntree\t%@\t/\tall\n", root];
    for (NSString *p in not_needed(root))
        if ([NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingString:p]]) [s appendFormat:@"drop\t%@\n", p];
    [s appendFormat:@"file\t%@/sbin/launchd\t/sbin/launchd.apple\t755\n", root];
    [s appendFormat:@"file\t%@/uvm-init\t/sbin/launchd\t755\n", helpers];
    for (NSString *n in @[@"uvm-init", @"uvm-net"]) [s appendFormat:@"file\t%@/%@\t/usr/local/uvm/%@\t755\n", helpers, n, n];
    [s appendString:@"drop\t/System/Cryptexes/App\nlink\t/System/Cryptexes/App\t/Volumes/safari\n"];
    change_jobs(s, root);
    return s;
}

static int open_image(NSString *helpers) {
    NSString *sealed = in_cache(@"base.dmg.aea"), *key;
    if (!access(in_cache(@"base.dmg").fileSystemRepresentation, R_OK)) return 0;
    if (run_tool(@[[helpers stringByAppendingPathComponent:@"uvm-base-key"], sealed], &key) || !key.length) return -1;
    key = [@"base64:" stringByAppendingString:[key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    if (run_tool(@[@"/usr/bin/aea", @"decrypt", @"-i", sealed, @"-o", in_cache(@"base.dmg"), @"-key-value", key], NULL)) {
        unlink(in_cache(@"base.dmg").fileSystemRepresentation);
        return -1;
    }
    return unlink(sealed.fileSystemRepresentation);
}

static void close_image(NSString *at) {
    if (run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", at], NULL)) run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", @"-force", at], NULL);
}

static NSString *temporary(NSString *name) { return [NSTemporaryDirectory() stringByAppendingPathComponent:name]; }

static bool is_mounted(NSString *at) {
    struct statfs s;
    char real[4096];
    return realpath(at.fileSystemRepresentation, real) && !statfs(real, &s) && !strcmp(s.f_mntonname, real);
}

void base_clean(void) {
    for (NSString *n in @[@"uvm-base", @"uvm-safari", @"uvm-own"])
        if (is_mounted(temporary(n))) close_image(temporary(n));
    for (NSString *n in @[@"uvm-base", @"uvm-safari", @"uvm-own", @"uvm-layer-1", @"uvm-layer-2"])
        if (!is_mounted(temporary(n))) [NSFileManager.defaultManager removeItemAtPath:temporary(n) error:nil];
    [NSFileManager.defaultManager removeItemAtPath:@FOLDERS error:nil];
}

bool new_folder(char *path) {
    mkdir(FOLDERS, 0700);
    strcpy(path, FOLDERS "/XXXXXX");
    return mkdtemp(path);
}

static NSString *mounted(NSString *image, NSString *name) {
    NSString *at = temporary(name);
    if (is_mounted(at)) close_image(at);
    [NSFileManager.defaultManager createDirectoryAtPath:at withIntermediateDirectories:YES attributes:nil error:nil];
    if (run_tool(@[@"/usr/bin/hdiutil", @"attach", @"-quiet", @"-nobrowse", @"-noverify", @"-readonly", @"-mountpoint", at, in_cache(image)], NULL))
        return fprintf(stderr, "error: %s can't be opened\n", image.UTF8String), nil;
    char real[4096];
    return realpath(at.fileSystemRepresentation, real) ? @(real) : at;
}

/* safari.img: a layer whose volume is where the base's /System/Cryptexes/App points to, with the program that tells the host about windows. */
static int make_safari(NSString *helpers) {
    NSString *at = mounted(@"safari.dmg", @"uvm-safari"), *made;
    if (!at) return -1;
    NSString *spec = write_file(@"safari-spec.txt", [[NSString stringWithFormat:@"volume\tsafari\nowner\troot\ntree\t%@\t/\tall\ndrop\t/.fseventsd\n"
                                                         "file\t%@/uvm-window\t/uvm-window\t755\n", at, helpers] dataUsingEncoding:NSUTF8StringEncoding]);
    int bad = run_tool(@[[helpers stringByAppendingPathComponent:@"hostfs"], @"image", spec, in_cache(@"safari.img")], &made);
    close_image(at);
    if (!bad) printf("safari %s", made.UTF8String);
    return bad;
}

int base_prepare(NSString *helpers) {
    NSString *disk = in_cache(@"base.img"), *spec = in_cache(@"base-spec.txt"), *made = nil;
    NSMutableString *recipe = [[@"5 " stringByAppendingString:kept_jobs] mutableCopy];
    for (NSString *n in @[@"uvm-init", @"uvm-net", @"uvm-window", @"hostfs"]) {
        NSData *d = [NSData dataWithContentsOfFile:[helpers stringByAppendingPathComponent:n]];
        uint64_t sum = 14695981039346656037ull;
        for (NSUInteger i = 0; i < d.length; i++) sum = (sum ^ ((const uint8_t *)d.bytes)[i]) * 1099511628211ull;
        [recipe appendFormat:@" %llx", sum];
    }
    if ([[NSString stringWithContentsOfFile:in_cache(@"base-recipe.txt") encoding:NSUTF8StringEncoding error:nil] isEqual:recipe]) return 0;
    if (fetch_base() || fetch_safari() || open_image(helpers)) return fprintf(stderr, "error: Apple's recovery system couldn't be fetched\n"), -1;
    blob list = map_file(@"base-trustcache.raw");
    for (NSString *n in @[@"uvm-init", @"uvm-net", @"uvm-window"]) {
        NSData *code = [NSData dataWithContentsOfFile:[helpers stringByAppendingPathComponent:n]];
        uint8_t hash[20];
        if (!code || code_hash((blob){(uint8_t *)code.bytes, code.length}, hash)) return fprintf(stderr, "error: %s isn't a signed program\n", n.UTF8String), -1;
        list = trust_add(list, hash);
        if (!list.data) return fprintf(stderr, "error: the base's trust cache can't be read\n"), -1;
    }
    list = trust_merge(list, map_file(@"safari-trustcache.raw"));
    if (!list.data) return fprintf(stderr, "error: Safari's trust cache can't be read\n"), -1;
    [[NSData dataWithBytesNoCopy:list.data length:list.len] writeToFile:in_cache(@"base-trust.raw") atomically:YES];
    NSString *at = mounted(@"base.dmg", @"uvm-base");
    if (!at || make_safari(helpers)) return -1;
    [spec_of(at, helpers) writeToFile:spec atomically:YES encoding:NSUTF8StringEncoding error:nil];
    int bad = run_tool(@[[helpers stringByAppendingPathComponent:@"hostfs"], @"image", spec, disk], &made);
    close_image(at);
    NSDictionary *facts = made ? [NSJSONSerialization JSONObjectWithData:[made dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    if (bad || !facts[@"volume"]) return fprintf(stderr, "error: the base disk couldn't be made\n"), -1;
    printf("base %s", made.UTF8String);
    printf("%.1f MB downloaded by this step\n", (double)fetched_bytes() / 1e6);
    BOOL ok = [facts[@"volume"] writeToFile:in_cache(@"base-volume.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil] &&
              [recipe writeToFile:in_cache(@"base-recipe.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return ok ? 0 : -1;
}

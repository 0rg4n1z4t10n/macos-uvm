#import "base.h"
#include "own.h"
#include <mach-o/dyld.h>
#include <unistd.h>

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

/* Apple's launchd, once it is process 1, starts these. They relieve the programs that run already. */
static void write_jobs(NSMutableString *spec) {
    NSDictionary *jobs = @{@"agent": @[@"agent", @"--ready", @"7071", @"--take-over", @"/private/var/run/uvm-agent.sock", @"--layer-services"],
                           @"net": @[@"follow", @"net"], @"dns": @[@"follow", @"dns"]};
    for (NSString *n in @[@"agent", @"dns", @"net"]) {
        NSString *label = [@"com.github.uvm." stringByAppendingString:n], *file = in_cache([label stringByAppendingString:@".plist"]);
        NSMutableDictionary *j = [@{@"Label": label, @"RunAtLoad": @YES, @"KeepAlive": @YES, @"POSIXSpawnType": @"Interactive",
                                    @"ProgramArguments": [@[@"/usr/local/uvm/uvm-init"] arrayByAddingObjectsFromArray:jobs[n]]} mutableCopy];
        if ([n isEqual:@"agent"]) j[@"StandardErrorPath"] = @"/private/var/log/uvm-agent.log";
        [[NSPropertyListSerialization dataWithPropertyList:j format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:file atomically:YES];
        [spec appendFormat:@"file\t%@\t/System/Library/LaunchDaemons/%@.plist\t644\n", file, label];
    }
}

static NSString *spec_of(NSString *root, NSString *helpers) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"volume\tuvm\nowner\troot\ntree\t%@\t/\tall\n", root];
    for (NSString *p in not_needed(root))
        if ([NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingString:p]]) [s appendFormat:@"drop\t%@\n", p];
    [s appendFormat:@"file\t%@/sbin/launchd\t/sbin/launchd.apple\t755\n", root];
    [s appendFormat:@"file\t%@/uvm-init\t/sbin/launchd\t755\n", helpers];
    for (NSString *n in @[@"uvm-init", @"uvm-net"]) [s appendFormat:@"file\t%@/%@\t/usr/local/uvm/%@\t755\n", helpers, n, n];
    write_jobs(s);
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

int base_prepare(NSString *helpers) {
    NSString *disk = in_cache(@"base.img"), *spec = in_cache(@"base-spec.txt"), *made = nil;
    NSMutableString *recipe = [@"2" mutableCopy];
    for (NSString *n in @[@"uvm-init", @"uvm-net", @"hostfs"]) {
        NSData *d = [NSData dataWithContentsOfFile:[helpers stringByAppendingPathComponent:n]];
        uint64_t sum = 14695981039346656037ull;
        for (NSUInteger i = 0; i < d.length; i++) sum = (sum ^ ((const uint8_t *)d.bytes)[i]) * 1099511628211ull;
        [recipe appendFormat:@" %llx", sum];
    }
    if ([[NSString stringWithContentsOfFile:in_cache(@"base-recipe.txt") encoding:NSUTF8StringEncoding error:nil] isEqual:recipe]) return 0;
    if (fetch_base() || open_image(helpers)) return fprintf(stderr, "error: Apple's recovery system couldn't be fetched\n"), -1;
    blob list = map_file(@"base-trustcache.raw");
    for (NSString *n in @[@"uvm-init", @"uvm-net"]) {
        NSData *code = [NSData dataWithContentsOfFile:[helpers stringByAppendingPathComponent:n]];
        uint8_t hash[20];
        if (!code || code_hash((blob){(uint8_t *)code.bytes, code.length}, hash)) return fprintf(stderr, "error: %s isn't a signed program\n", n.UTF8String), -1;
        list = trust_add(list, hash);
        if (!list.data) return fprintf(stderr, "error: the base's trust cache can't be read\n"), -1;
    }
    [[NSData dataWithBytesNoCopy:list.data length:list.len] writeToFile:in_cache(@"base-trust.raw") atomically:YES];
    NSString *at = [NSTemporaryDirectory() stringByAppendingPathComponent:@"uvm-base"];
    [NSFileManager.defaultManager createDirectoryAtPath:at withIntermediateDirectories:YES attributes:nil error:nil];
    if (run_tool(@[@"/usr/bin/hdiutil", @"attach", @"-quiet", @"-nobrowse", @"-noverify", @"-readonly", @"-mountpoint", at, in_cache(@"base.dmg")], NULL))
        return fprintf(stderr, "error: Apple's recovery system can't be opened\n"), -1;
    char real[4096];
    if (realpath(at.fileSystemRepresentation, real)) at = @(real);
    [spec_of(at, helpers) writeToFile:spec atomically:YES encoding:NSUTF8StringEncoding error:nil];
    int bad = run_tool(@[[helpers stringByAppendingPathComponent:@"hostfs"], @"image", spec, disk], &made);
    if (run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", at], NULL)) run_tool(@[@"/usr/bin/hdiutil", @"detach", @"-quiet", @"-force", at], NULL);
    NSDictionary *facts = made ? [NSJSONSerialization JSONObjectWithData:[made dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    if (bad || !facts[@"volume"]) return fprintf(stderr, "error: the base disk couldn't be made\n"), -1;
    printf("base %s", made.UTF8String);
    BOOL ok = [facts[@"volume"] writeToFile:in_cache(@"base-volume.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil] &&
              [recipe writeToFile:in_cache(@"base-recipe.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return ok ? 0 : -1;
}

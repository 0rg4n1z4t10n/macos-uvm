#import "releases.h"

#include <limits.h>
#include <mach-o/dyld.h>
#include <unistd.h>

static NSString *const list = @
#include "releases.inc"
;

NSArray<NSDictionary *> *releases_all(void) {
    static NSArray *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ all = [NSJSONSerialization JSONObjectWithData:[list dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] ?: @[]; });
    return all;
}

NSString *release_name(NSDictionary *r) { return r[@"name"] ?: r[@"version"]; }

NSDictionary *release_named(NSString *name) {
    for (NSDictionary *r in releases_all()) if ([release_name(r) isEqual:name] || [r[@"build"] isEqual:name]) return r;
    return nil;
}

NSString *release_major(NSDictionary *r) {
    NSArray<NSString *> *n = [(NSString *)r[@"version"] componentsSeparatedByString:@"."];
    return [n[0] isEqual:@"10"] && n.count > 1 ? [NSString stringWithFormat:@"10.%@", n[1]] : n[0];
}

/* The releases of macOS 11 that are only there as whole updates and whose drivers' places are known (old/fetch/pieces-VERSION.txt). Those with a restore image need no such list. */
static NSString *const planned[] = {
#include "old-plans.inc"
};
static bool old_ready(NSDictionary *r) {
    if ([r[@"recovery"][@"from"] isEqual:@"image"]) return true;
    for (size_t i = 0; i < sizeof planned / sizeof *planned; i++) if ([planned[i] isEqual:release_name(r)]) return true;
    return false;
}

bool release_is_intel(NSDictionary *r) { return [r[@"arch"] isEqual:@"x86_64"]; }

NSString *intel_tools(void) {
    const char *own = getenv("UVM_INTEL");
    char path[PATH_MAX] = "", real[PATH_MAX] = "";
    uint32_t size = sizeof path;
    if (!own && (_NSGetExecutablePath(path, &size) || !realpath(path, real))) return nil;
    NSString *folder = own ? @(own) : [[@(real) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"../Resources/intel"];
    return access([folder stringByAppendingPathComponent:@"tests.sh"].fileSystemRepresentation, R_OK) ? nil : folder;
}

NSString *intel_keys(void) {
    const char *cache = getenv("UVM_CACHE"), *own = getenv("UVM_INTEL_KEYS");
    if (own) return @(own);
    NSString *first = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    for (NSString *f in @[[NSString stringWithFormat:@"%@/smc-keys", cache ? @(cache) : first], [first stringByAppendingPathComponent:@"smc-keys"], [first stringByAppendingPathComponent:@"lab/smc-keys"]])
        if (!access(f.fileSystemRepresentation, R_OK)) return f;
    return nil;
}

static bool is(const char *name, const char *value) { return getenv(name) && !strcmp(getenv(name), value); }

/* From 11.3 to 11.7.10: Boot Test 0.0.69 on a real Mac, 31 December 2026, drawn on the graphics card. Every app of Recovery passed, DiagsLoader only as the first app of a VM.
 * Up to 11.2.3 the service that makes icons crashes with 11.4's drivers, and 11.7.11 hasn't run again since the tests were corrected. */
bool release_drivers_tried(NSDictionary *r) {
    return !release_is_intel(r) && [release_major(r) isEqual:@"11"] && [(NSString *)r[@"version"] componentsSeparatedByString:@"."][1].intValue >= 3 && ![r[@"version"] isEqual:@"11.7.11"];
}

NSString *release_drivers(NSDictionary *r) {
    if (![release_major(r) isEqual:@"11"] || release_is_intel(r) || !old_ready(r) || is("OLD_GRAPHICS", "off") || is("SCREEN", "plain")) return nil;
    if (!is("OLD_GRAPHICS", "on") && (!release_drivers_tried(r) || is("UVM_VMM_SECURE", "1"))) return nil;
    return [(NSString *)r[@"version"] componentsSeparatedByString:@"."][1].intValue < 4 ? @"11.4" : r[@"version"];
}

NSString *release_folder(NSDictionary *r) {
    if ([release_name(r) isEqual:@"27.3.1"]) return @"";
    NSString *own = [@"other-macos" stringByAppendingPathComponent:release_name(r)];
    return release_drivers(r) ? [own stringByAppendingPathComponent:@"graphics"] : own;
}

NSString *release_unopened(NSDictionary *r, bool full) {
    NSDictionary *part = r[full ? @"full" : @"recovery"];
    return release_is_intel(r) && ![part[@"from"] isEqual:@"none"] ? @"it's for Intel Macs, and for now only the automatic tests start those" : release_lacks(r, full);
}

NSString *release_lacks(NSDictionary *r, bool full) {
    NSDictionary *part = r[full ? @"full" : @"recovery"];
    int major = release_major(r).intValue;
    if ([part[@"from"] isEqual:@"none"]) return part[@"why"] ?: @"not offered by Apple";
    /* UVM_TESTS_UPDATES=1 tries them. */
    if ([part[@"from"] isEqual:@"updates"] && !getenv("UVM_TESTS_UPDATES")) return @"in full it takes Apple's updates, and none of them has worked yet";
    if (release_is_intel(r)) return !intel_tools() ? @"it's for Intel Macs, and this build can't start those yet" : !intel_keys() ? @"it's for Intel Macs, and needs the file smc-keys in this app's folder" : nil;
    if (!full) return major == 11 && !old_ready(r) ? @"its drivers aren't sorted yet" : nil;
    if (major == 11) return @"all of macOS 11 doesn't start yet";
    if (major < 13 && ![r[@"version"] isEqual:@"12.6.1"]) return @"the places in its kernel that all of macOS needs aren't known yet";
    return nil;
}

double release_download(NSDictionary *r, bool full) {
    double n = [(NSNumber *)r[full ? @"full" : @"recovery"][@"bytes"] doubleValue];
    if (n < 1e8) n = 0;
    return (n > 0 ? n : release_is_intel(r) ? full ? 6e9 : 0.5e9 : full ? 14e9 : 1e9) / 1e9;
}

double release_disk(NSDictionary *r, bool full) {
    if (release_is_intel(r)) return !full ? 6 : [release_major(r) componentsSeparatedByString:@"."].lastObject.intValue < 13 ? 25 : 36;
    return full ? 26 : ([release_major(r) isEqual:@"11"] ? 9 : 5) + release_download(r, false);
}

double release_minutes(NSDictionary *r, bool full) { return release_is_intel(r) ? full ? 60 : 12 : full ? 55 : [release_major(r) isEqual:@"11"] ? 10 : 6; }

NSArray<NSDictionary *> *releases_picked(NSArray<NSString *> *words, bool full, NSString **bad) {
    NSMutableArray *picked = [NSMutableArray array];
    for (NSString *w in words) {
        NSMutableSet *had = [NSMutableSet set];
        bool found = false;
        for (NSDictionary *r in releases_all()) {
            NSString *major = release_major(r);
            bool newest = [w isEqual:@"newest"] && !release_lacks(r, full) && ![had containsObject:major];
            if (newest) [had addObject:major];
            if (newest || [w isEqual:@"all"] || [w isEqual:major] || r == release_named(w)) {
                found = true;
                if (![picked containsObject:r]) [picked addObject:r];
            }
        }
        if (!found) return *bad = w, nil;
    }
    return picked;
}

NSArray<NSDictionary *> *releases_in_turn(NSArray<NSDictionary *> *picked) {
    NSMutableArray *ends = [NSMutableArray array], *others = [NSMutableArray array];
    for (NSDictionary *r in releases_all()) {
        if (![picked containsObject:r]) continue;
        bool first = true, last = true, after = false;
        for (NSDictionary *o in picked) {
            if (![release_major(o) isEqual:release_major(r)]) continue;
            if (o == r) after = true;
            else if (after) last = false;
            else first = false;
        }
        [first || last ? ends : others addObject:r];
    }
    return [ends arrayByAddingObjectsFromArray:others];
}

bool part_skipped(NSDictionary *line) {
    if (![line[@"what"] isEqual:@"end"]) return false;
    NSString *seen = [line[@"seen"] isKindOfClass:[NSString class]] ? line[@"seen"] : @"";
    return [line[@"result"] isEqual:@"no room"] || ([line[@"result"] isEqual:@"left out"] && ([seen hasSuffix:@" GB are free"] || [seen hasSuffix:@" isn't here"]));
}

int parts_skipped(NSString *folder) {
    NSMutableSet *skipped = [NSMutableSet set];
    NSString *all = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"steps.jsonl"] encoding:NSUTF8StringEncoding error:nil];
    for (NSString *l in [all componentsSeparatedByString:@"\n"]) {
        NSDictionary *d = l.length ? [NSJSONSerialization JSONObjectWithData:[l dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if (![d isKindOfClass:[NSDictionary class]] || ![d[@"part"] isKindOfClass:[NSString class]] || ![d[@"what"] isEqual:@"end"]) continue;
        part_skipped(d) ? [skipped addObject:d[@"part"]] : [skipped removeObject:d[@"part"]];
    }
    int n = 0;
    for (NSString *one in skipped) n += ![one hasPrefix:@"turns-"];
    return n;
}

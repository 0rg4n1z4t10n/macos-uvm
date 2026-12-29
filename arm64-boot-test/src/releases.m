#import "releases.h"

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

/* macOS 11 needs a kernel joined out of parts whose places are known for these alone (old/fetch/old.m). */
static bool old_ready(NSString *v) { return [@[@"11.0.1", @"11.1", @"11.2.3", @"11.3", @"11.3.1", @"11.4", @"11.6", @"11.7.11"] containsObject:v]; }

NSString *release_lacks(NSDictionary *r, bool full) {
    NSDictionary *part = r[full ? @"full" : @"recovery"];
    int major = release_major(r).intValue;
    if ([part[@"from"] isEqual:@"none"]) return part[@"why"] ?: @"not offered by Apple";
    if (!full) return major == 11 && !old_ready(r[@"version"]) ? @"its drivers aren't sorted yet" : nil;
    if (major == 11) return @"all of macOS 11 doesn't start yet";
    if (major < 14 && ![@[@"13.6", @"12.6.1"] containsObject:r[@"version"]]) return @"the places in its kernel that all of macOS needs aren't known yet";
    return nil;
}

double release_download(NSDictionary *r, bool full) {
    double n = [(NSNumber *)r[full ? @"full" : @"recovery"][@"bytes"] doubleValue];
    return (n ?: full ? 14e9 : 1e9) / 1e9;
}

double release_disk(NSDictionary *r, bool full) { return full ? 45 : 5 + release_download(r, false); }

double release_minutes(bool full) { return full ? 55 : 6; }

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

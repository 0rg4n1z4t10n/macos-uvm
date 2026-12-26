/* What programs and the Dock say to each other, for uvm-window, which stands in for the Dock in the guest: recovery has none, and the Mac's own one shows the windows.
 * The messages were worked out by watching Apple's programs (docs/journey/notes/11). All of them go to com.apple.dock.server or to the port a program sends there first. */
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

enum {
    DOCK_HELLO = 96519,    /* from a program that starts, with its port */
    DOCK_RESTORE = 96509,  /* from a program that wants a window back; the window's number is at byte 40 */
    PROGRAM_SELECT = 97000,   /* window: bring it back or to the front */
    PROGRAM_FINISHED = 97003, /* window, 0, 1 if it went into the Dock or 0 if it came out */
    PROGRAM_MENU = 97005,     /* answered with the program's own entries for its Dock menu */
    PROGRAM_CHOOSE = 97014,   /* command, tag and four zeros: an entry of that menu was chosen */
};

/* A program's Dock menu: the word "alea", then one value. Each starts with its type: 0 a text (length, UTF-16), 1 a number (CFNumberType, size, bytes), 2 a yes or no
 * (a byte), 3 a list (count, values), 4 a dictionary (count, then names and values in turn). Counts have 8 bytes, types 4. */
typedef struct { const uint8_t *at, *end; } dock_data;

static inline bool dock_take(dock_data *d, void *to, uint64_t n) {
    if ((uint64_t)(d->end - d->at) < n) return false;
    memcpy(to, d->at, n);
    d->at += n;
    return true;
}

static inline id dock_value(dock_data *d, int depth) {
    uint32_t type;
    uint64_t n;
    if (depth > 12 || !dock_take(d, &type, 4)) return nil;
    if (type == 2) {
        uint8_t yes;
        return dock_take(d, &yes, 1) ? @(yes != 0) : nil;
    }
    uint32_t kind = 0;
    if ((type == 1 && !dock_take(d, &kind, 4)) || type > 4 || !dock_take(d, &n, 8)) return nil;
    if (type == 1) {
        int64_t v = 0;
        int32_t v4 = 0;
        int16_t v2 = 0;
        double real = 0;
        float real4 = 0;
        if (n > 8 || (uint64_t)(d->end - d->at) < n) return nil;
        const void *from = d->at;
        d->at += n;
        if (kind == 5 || kind == 12) return n == 4 ? (memcpy(&real4, from, 4), @(real4)) : @0;
        if (kind == 6 || kind == 13) return n == 8 ? (memcpy(&real, from, 8), @(real)) : @0;
        if (n == 8) return memcpy(&v, from, 8), @(v);
        if (n == 4) return memcpy(&v4, from, 4), @(v4);
        if (n == 2) return memcpy(&v2, from, 2), @(v2);
        return n == 1 ? @(*(const int8_t *)from) : nil;
    }
    if (n > (uint64_t)(d->end - d->at)) return nil;
    if (type == 0) {
        if (n * 2 > (uint64_t)(d->end - d->at)) return nil;
        NSString *s = [[NSString alloc] initWithBytes:d->at length:n * 2 encoding:NSUTF16LittleEndianStringEncoding];
        d->at += n * 2;
        return s;
    }
    NSMutableArray *list = [NSMutableArray array];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (uint64_t i = 0; i < n; i++) {
        id name = type == 4 ? dock_value(d, depth + 1) : nil, v = type == 3 || name ? dock_value(d, depth + 1) : nil;
        if (!v || (type == 4 && ![name isKindOfClass:NSString.class])) return nil;
        if (type == 3) [list addObject:v];
        else names[(NSString *)name] = v;
    }
    return type == 3 ? list : names;
}

/* The entries as {t: title, n: "COMMAND TAG", d: disabled, m: modifiers that show it in place of the one before, s: its mark, c: its own entries}, {} for a line.
 * Without the program's windows (command 1), which the Mac's side lists itself, and without lines at the ends. */
static inline NSArray *dock_entries(NSArray *from) {
    NSMutableArray *out = [NSMutableArray array];
    if (![from isKindOfClass:NSArray.class]) return out;
    for (NSDictionary *e in from) {
        if (![e isKindOfClass:NSDictionary.class] || [e[@"command"] isEqual:@1]) continue;
        NSString *title = e[@"name"];
        if ([e[@"separator"] boolValue] || ![title isKindOfClass:NSString.class] || !title.length) {
            if (out.count && [out.lastObject count]) [out addObject:@{}];
            continue;
        }
        NSMutableDictionary *d = [@{@"t": title} mutableCopy];
        if (e[@"sub"]) d[@"c"] = dock_entries(e[@"sub"]);
        else if (e[@"command"]) d[@"n"] = [NSString stringWithFormat:@"%lld %lld", [e[@"command"] longLongValue], [e[@"tag"] longLongValue]];
        else d[@"d"] = @1;
        if (e[@"enabled"] && ![e[@"enabled"] boolValue]) d[@"d"] = @1;
        if ([e[@"modifiers"] intValue]) d[@"m"] = e[@"modifiers"];
        if ([e[@"mark"] intValue]) d[@"s"] = e[@"mark"];
        [out addObject:d];
    }
    while (out.count && ![out.lastObject count]) [out removeLastObject];
    return out;
}

static inline NSArray *dock_menu(const void *data, size_t size) {
    dock_data d = {data, (const uint8_t *)data + size};
    uint32_t word;
    if (!dock_take(&d, &word, 4) || memcmp(&word, "alea", 4)) return nil;
    id all = dock_value(&d, 0);
    return [all isKindOfClass:NSArray.class] ? dock_entries(all) : nil;
}

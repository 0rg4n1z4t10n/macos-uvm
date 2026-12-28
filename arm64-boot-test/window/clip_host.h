#pragma once
/* The Mac's side of clip.h. Off in a remote session, where somebody else could read the clipboard, and by the entry "Share Clipboard" in the VM's menu. */
#include "clip.h"

#define CLIP_SETTINGS @"io.github.0rg4n1z4t10n.macos-uvm"
static bool clip_given; /* the program that runs the VM lets this one, for an app of its own, share it */
static bool clip_never(void) {
    const char *s = getenv("UVM_CLIPBOARD");
    return (s && *s == '0') || (mine && !clip_given);
}
static NSUserDefaults *clip_settings(void) {
    static NSUserDefaults *d;
    return d = d ?: [[NSUserDefaults alloc] initWithSuiteName:CLIP_SETTINGS];
}
static bool clip_on(void) { return !clip_never() && ![clip_settings() boolForKey:@"clipboardOff"]; }

static NSInteger clip_told = -1; /* the Mac's clipboard that the guest knows of, by its count */

/* Which kinds there are, without reading any. macOS asks the user only when a program reads. */
static void clip_offer(void) {
    NSPasteboard *p = NSPasteboard.generalPasteboard;
    bool may = clip_on() && NSApp.isActive;
    NSInteger now = may ? p.changeCount : -1;
    if (now == clip_told) return;
    clip_told = now;
    NSArray *types = may ? p.types : nil;
    NSString *letters = types && !clip_secret(types) ? clip_letters(types) : @"";
    say(letters.length ? [NSString stringWithFormat:@"clip offer %@\n", letters] : @"clip none\n");
}

static void clip_watch(void) {
    if (clip_never()) return;
    for (NSNotificationName n in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { (void)x, clip_offer(); }];
    [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) { (void)t; if (NSApp.isActive) clip_offer(); }];
}

/* A line from the guest that begins with "clip ". On the main thread. */
static void clip_from_guest(NSString *line) {
    NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
    NSPasteboard *p = NSPasteboard.generalPasteboard;
    bool may = clip_on() && NSApp.isActive;
    if (part.count == 3 && [part[1] isEqual:@"want"] && part[2].length == 1) {
        NSString *type = clip_type((char)[part[2] characterAtIndex:0]);
        NSData *d = may && type && p.changeCount == clip_told && !clip_secret(p.types) ? [p dataForType:type] : nil;
        if (d.length > CLIP_MOST) d = nil;
        note([NSString stringWithFormat:@"the guest pastes, kind %@: %lu bytes", part[2], (unsigned long)d.length]);
        say([NSString stringWithFormat:@"clip data %@ %@\n", part[2], [d base64EncodedStringWithOptions:0] ?: @""]);
    } else if (part.count > 2 && [part[1] isEqual:@"give"] && may) {
        NSMutableDictionary<NSString *, NSData *> *all = [NSMutableDictionary dictionary];
        for (NSString *one in [part subarrayWithRange:NSMakeRange(2, part.count - 2)]) {
            NSString *type = one.length > 2 ? clip_type((char)[one characterAtIndex:0]) : nil;
            NSData *d = type ? [[NSData alloc] initWithBase64EncodedString:[one substringFromIndex:2] options:0] : nil;
            if (d.length) all[type] = d;
        }
        if (!all.count) return;
        [p clearContents];
        for (NSString *type in all) [p setData:all[type] forType:type];
        clip_told = p.changeCount; /* the guest has it already */
        note([NSString stringWithFormat:@"the guest copied %lu kinds", (unsigned long)all.count]);
    }
}

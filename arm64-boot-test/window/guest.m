/* Runs in the guest beside a program with windows, started through the agent. Its output lists the windows after each change:
 *   windows N WIDTH HEIGHT (of the screen), then N lines "ID PID LAYER X Y WIDTH HEIGHT TITLE", front to back, in points from the top left corner of the screen.
 * and once a line "icon NAME DATA", the first program's name and its .icns file in base64.
 * Its input is what the host's windows get, one line each:
 *   menus                    answered by a line "menus JSON", the first program's menu bar and its windows in the Dock
 *   choose TITLE PLACE...    the entry of that name at that place of the menu bar
 *   raise WINDOW             that window in front of the program's others
 *   dock X Y WIDTH HEIGHT SIDE   where the Mac's Dock is, so that zoomed windows stop there; SIDE is 2 for the bottom, 3 left, 4 right
 *   reopen     quit     (what the Dock sends to a program: open a window if there is none, and end)
 *   mouse TYPE BUTTON CLICKS X Y FLAGS     scroll X Y DX DY     key CODE DOWN FLAGS (DOWN is 2 for a repeat)     (types, codes and flags as in CGEventTypes.h)
 * uvm-window --ready             status 0 if the window server takes connections, else 75. It runs for a while before it does, and a program that starts then has no windows
 * uvm-window --wait SECONDS      ends with status 0 once a program shows a window, else with 1
 * uvm-window --picture FILE      a small JPEG of the screen as the window server sees it, in base64, and facts about the display */
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <libproc.h>
#include <servers/bootstrap.h>

/* Windows of programs, without the menu bar's strips, the pointer and the desktop. Ends when the window server can't be reached. */
static NSString *listing(void) {
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    if (!all) fputs("the window server gives no list\n", stderr), exit(75);
    NSMutableString *s = [NSMutableString string];
    CGSize screen = CGDisplayBounds(CGMainDisplayID()).size;
    int n = 0;
    for (NSDictionary *w in all) {
        CGRect r;
        if ([w[(id)kCGWindowAlpha] doubleValue] == 0 || !CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r)) continue;
        int layer = [w[(id)kCGWindowLayer] intValue];
        if (layer < 0 || layer == kCGMainMenuWindowLevel || layer == kCGStatusWindowLevel || layer >= 1000) continue;
        if (r.origin.y <= 0 && r.origin.x <= 0 && r.size.width >= screen.width && r.size.height <= 40) continue;
        NSString *title = [w[(id)kCGWindowName] ?: w[(id)kCGWindowOwnerName] ?: @"" stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet] ?: @"";
        [s appendFormat:@"%@ %@ %@ %.0f %.0f %.0f %.0f %@\n", w[(id)kCGWindowNumber], w[(id)kCGWindowOwnerPID], w[(id)kCGWindowLayer], r.origin.x, r.origin.y,
                        r.size.width, r.size.height, title];
        n++;
    }
    return [NSString stringWithFormat:@"windows %d %.0f %.0f\n%@", n, screen.width, screen.height, s];
}

static void post(CGEventRef e, uint64_t flags) {
    if (!e) return;
    CGEventSetFlags(e, (CGEventFlags)flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static pid_t program; /* the first one with a window */

/* As the Dock does it. Where such events don't arrive, the program's usual shortcut has to do. */
static void ask_program(AEEventID what, CGKeyCode key) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSAppleEventDescriptor *to = [NSAppleEventDescriptor descriptorWithProcessIdentifier:program];
        NSAppleEventDescriptor *e = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:what targetDescriptor:to returnID:kAutoGenerateReturnID
                                                                       transactionID:kAnyTransactionID];
        NSError *bad = nil;
        [e sendEventWithOptions:NSAppleEventSendWaitForReply timeout:3 error:&bad];
        fprintf(stderr, "the program was asked to %s: %s\n", what == kAEQuitApplication ? "end" : "open a window", bad ? bad.description.UTF8String : "done");
        if (!bad || bad.code == errAETimeout || bad.code == userCanceledErr) return;
        for (int down = 1; down >= 0; down--) post(CGEventCreateKeyboardEvent(NULL, key, down), kCGEventFlagMaskCommand);
    });
}

/* The program's menus and windows, as accessibility tells them. Allowed by the entitlement com.apple.private.tcc.allow. */
static dispatch_queue_t menus;
static id ax(id of, NSString *what) {
    CFTypeRef v = NULL;
    return AXUIElementCopyAttributeValue((__bridge AXUIElementRef)of, (__bridge CFStringRef)what, &v) ? nil : CFBridgingRelease(v);
}

static id application(void) {
    id a = CFBridgingRelease(AXUIElementCreateApplication(program));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)a, 2);
    return a;
}

/* An entry as {t: title, i: its action, d: disabled, k g m: its shortcut, s: its mark, a: shown with Option in place of the one before, c: its own entries}. */
static NSArray *entries(id menu, int depth) {
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger n = 0;
    NSArray *names = @[@"AXTitle", @"AXEnabled", @"AXIdentifier", @"AXMenuItemCmdChar", @"AXMenuItemCmdGlyph", @"AXMenuItemCmdModifiers", @"AXMenuItemMarkChar", @"AXMenuItemPrimaryUIElement",
                       @"AXChildren"];
    for (id item in ax(menu, @"AXChildren")) {
        CFArrayRef got = NULL;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        [out addObject:d];
        if (!depth && !n++) continue; /* The Apple menu, which the Mac has itself. Reading it has the app ask about disks and more. */
        if (AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)item, (__bridge CFArrayRef)names, 0, &got)) continue;
        NSArray *v = CFBridgingRelease(got);
        id (^text)(int) = ^id(int i) { return [v[(NSUInteger)i] isKindOfClass:NSString.class] && [v[(NSUInteger)i] length] ? v[(NSUInteger)i] : nil; };
        id (^number)(int) = ^id(int i) { return [v[(NSUInteger)i] isKindOfClass:NSNumber.class] ? v[(NSUInteger)i] : nil; };
        d[@"t"] = text(0);
        d[@"i"] = text(2);
        d[@"k"] = text(3);
        d[@"s"] = text(6);
        if (number(1) && ![number(1) boolValue]) d[@"d"] = @1;
        if ([number(4) intValue]) d[@"g"] = number(4);
        if ([number(5) intValue]) d[@"m"] = number(5);
        if (CFGetTypeID((__bridge CFTypeRef)v[7]) == AXUIElementGetTypeID()) d[@"a"] = @1;
        id below = [v[8] isKindOfClass:NSArray.class] ? [v[8] firstObject] : nil;
        if (below && depth < 5 && [ax(below, @"AXRole") isEqual:@"AXMenu"]) d[@"c"] = entries(below, depth + 1);
    }
    return out;
}

static CGWindowID number_of(id window) {
    static AXError (*get)(AXUIElementRef, CGWindowID *); /* not in the headers */
    if (!get) get = dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    CGWindowID n = 0;
    return get && !get((__bridge AXUIElementRef)window, &n) ? n : 0;
}

/* A program that still starts doesn't answer yet, so it's asked again for a while. */
static void tell_menus(int tries) {
    dispatch_async(menus, ^{
        id a = application(), bar = ax(a, @"AXMenuBar");
        if (!bar && tries > 1) return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), menus, ^{ tell_menus(tries - 1); });
        if (!bar) return (void)fputs("the program's menus can't be read\n", stderr);
        NSMutableArray *list = [NSMutableArray array];
        for (id w in ax(a, @"AXWindows")) if ([ax(w, @"AXMinimized") boolValue]) [list addObject:@{@"t": ax(w, @"AXTitle") ?: @"", @"n": @(number_of(w))}];
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"bar": entries(bar, 0), @"away": list} options:0 error:nil];
        NSString *all = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        /* Only ASCII, since the host may get it in pieces. */
        NSMutableString *line = [NSMutableString stringWithString:@"menus "];
        for (NSUInteger i = 0; i < all.length; i++) {
            unichar c = [all characterAtIndex:i];
            [line appendFormat:c < 128 ? @"%c" : @"\\u%04x", c];
        }
        [line appendString:@"\n"];
        flockfile(stdout);
        fputs(line.UTF8String, stdout);
        fflush(stdout);
        funlockfile(stdout);
    });
}

/* "TITLE PLACE...": what is at that place, if it still has that name. */
static id at_place(id from, NSString *line) {
    NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
    for (NSUInteger i = 1; i < part.count; i++) {
        if (i > 1) from = [ax(from, @"AXChildren") firstObject];
        NSArray *all = ax(from, @"AXChildren");
        NSUInteger n = (NSUInteger)part[i].integerValue;
        if (n >= all.count) return nil;
        from = all[n];
    }
    return [ax(from, @"AXTitle") ?: @"" isEqual:part[0].stringByRemovingPercentEncoding] ? from : nil;
}

static void choose(NSString *line, bool window) {
    dispatch_async(menus, ^{
        id a = application(), item = nil;
        if (!window) item = at_place(ax(a, @"AXMenuBar"), line);
        else for (id w in ax(a, @"AXWindows")) if ((int)number_of(w) == line.intValue) item = w;
        if (!item) return (void)fprintf(stderr, "no longer there: %s\n", line.UTF8String);
        if (window) {
            AXUIElementSetAttributeValue((__bridge AXUIElementRef)item, (__bridge CFStringRef)@"AXMinimized", kCFBooleanFalse);
            AXUIElementSetAttributeValue((__bridge AXUIElementRef)item, (__bridge CFStringRef)@"AXMain", kCFBooleanTrue);
        }
        AXError bad = AXUIElementPerformAction((__bridge AXUIElementRef)item, window ? (__bridge CFStringRef)@"AXRaise" : (__bridge CFStringRef)@"AXPress");
        if (bad) fprintf(stderr, "%s: accessibility's error %d\n", line.UTF8String, bad);
    });
}

static void put_dock(const char *place) {
    double x, y, w, h;
    int side;
    int (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID"), (*set)(int, CGRect, int) = dlsym(RTLD_DEFAULT, "SLSSetDockRectWithReason");
    if (me && set && sscanf(place, "%lf %lf %lf %lf %d", &x, &y, &w, &h, &side) == 5) set(me(), CGRectMake(x, y, w, h), side);
}

static void input(const char *line) {
    if (!strncmp(line, "menus", 5)) return tell_menus(1);
    if (!strncmp(line, "dock ", 5)) return put_dock(line + 5);
    if (!strncmp(line, "choose ", 7) || !strncmp(line, "raise ", 6)) {
        bool window = *line == 'r';
        return choose([@(line + (window ? 6 : 7)) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet], window);
    }
    if (!strncmp(line, "reopen", 6)) return ask_program(kAEReopenApplication, 45);
    if (!strncmp(line, "quit", 4)) return ask_program(kAEQuitApplication, 12);
    static CGEventSourceRef source;
    if (!source) source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    int type, button, clicks, code, down;
    double x, y, dx, dy;
    unsigned long long flags;
    if (sscanf(line, "mouse %d %d %d %lf %lf %llu", &type, &button, &clicks, &x, &y, &flags) == 6) {
        CGEventRef e = CGEventCreateMouseEvent(source, (CGEventType)type, CGPointMake(x, y), (CGMouseButton)button);
        if (e) CGEventSetIntegerValueField(e, kCGMouseEventClickState, clicks);
        post(e, flags);
    } else if (sscanf(line, "scroll %lf %lf %lf %lf", &x, &y, &dx, &dy) == 4) {
        static double left_x, left_y;
        left_x += dx, left_y += dy;
        int32_t by_x = (int32_t)left_x, by_y = (int32_t)left_y;
        left_x -= by_x, left_y -= by_y;
        if (!by_x && !by_y) return;
        CGEventRef e = CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 2, by_y, by_x);
        if (e) CGEventSetLocation(e, CGPointMake(x, y));
        post(e, 0);
    } else if (sscanf(line, "key %d %d %llu", &code, &down, &flags) == 3) {
        CGEventRef e = CGEventCreateKeyboardEvent(source, (CGKeyCode)code, down != 0);
        if (e && down == 2) CGEventSetIntegerValueField(e, kCGKeyboardEventAutorepeat, 1);
        post(e, flags);
    }
}

/* "icon NAME DATA" for the first program with a window: its name and its .icns file in base64, read from its own folder. */
static NSString *icon(NSString *list) {
    int id, pid, layer;
    double x, y, w, h;
    char file[PROC_PIDPATHINFO_MAXSIZE];
    for (NSString *l in [list componentsSeparatedByString:@"\n"]) {
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf", &id, &pid, &layer, &x, &y, &w, &h) != 7 || layer || proc_pidpath(pid, file, sizeof file) <= 0) continue;
        program = pid;
        NSString *contents = [[@(file) stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[contents stringByAppendingPathComponent:@"Info.plist"]];
        NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: [@(file) lastPathComponent], *from = info[@"CFBundleIconFile"] ?: @"AppIcon";
        if (!from.pathExtension.length) from = [from stringByAppendingPathExtension:@"icns"];
        NSData *data = [NSData dataWithContentsOfFile:[[contents stringByAppendingPathComponent:@"Resources"] stringByAppendingPathComponent:from]];
        return [NSString stringWithFormat:@"icon %@ %@\n", [name stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet],
                                          [data base64EncodedStringWithOptions:0] ?: @"-"];
    }
    return nil;
}

/* What the window server needs from its first program, as nobody logs in here. It keeps both for all programs that start later.
 * It shows nothing until loginwindow tells it to begin, or for 30 s. And recovery has the drawings of the dark look only (SystemAppearance.bundle): in the light
 * one, the default, windows get no backgrounds, title bars no color, and a tab bar ends its app. */
static void begin(void) {
    int (*me)(void) = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSMainConnectionID");
    void (*set)(int) = dlsym(RTLD_DEFAULT, "SLSSetAppearanceThemeLegacy");
    int (*show)(void) = dlsym(RTLD_DEFAULT, "SLSInitialEnableOfDisplayUpdates");
    if (!me || !set || !show) return (void)fputs("the window server can't be told to begin\n", stderr);
    me();
    set(1);
    show();
}

static int wait_for_window(int seconds) {
    for (int i = 0; i < seconds * 50; i++, usleep(20000)) {
        @autoreleasepool {
            for (NSString *l in [listing() componentsSeparatedByString:@"\n"]) {
                int id, pid, layer;
                double x, y, w, h;
                if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf", &id, &pid, &layer, &x, &y, &w, &h) == 7 && !layer && w > 50 && h > 50) return puts(l.UTF8String), 0;
            }
        }
    }
    return 1;
}

static int picture(const char *file) {
    CGDirectDisplayID d = CGMainDisplayID();
    float red[256], green[256], blue[256];
    uint32_t n = 0;
    CGGetDisplayTransferByTable(d, 256, red, green, blue, &n);
    printf("display %u active %d online %d asleep %d, brightest %.2f %.2f %.2f\n", d, CGDisplayIsActive(d), CGDisplayIsOnline(d), CGDisplayIsAsleep(d), n ? red[n - 1] : -1, n ? green[n - 1] : -1,
           n ? blue[n - 1] : -1);
    printf("session %s\n", [[(__bridge_transfer NSDictionary *)CGSessionCopyCurrentDictionary() description] stringByReplacingOccurrencesOfString:@"\n" withString:@""].UTF8String ?: "none");
    /* Not in the headers since macOS 15, but still in the library. */
    CGImageRef (*take)(CGDirectDisplayID) = dlsym(RTLD_DEFAULT, "CGDisplayCreateImage"), i = take ? take(d) : NULL;
    if (!i) return puts("no picture"), 1;
    size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i), lit = 0, small = 720;
    uint32_t *p = calloc(w * h, 4);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(p, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), i);
    for (size_t k = 0; k < w * h; k++) lit += (p[k] & 0xffffff) != 0;
    printf("the guest's own picture: %zu of %zu pixels aren't black\n", lit, w * h);
    CGContextRef s = CGBitmapContextCreate(NULL, small, small * h / w, 8, small * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(s, CGRectMake(0, 0, small, small * h / w), i);
    CGImageRef out = CGBitmapContextCreateImage(s);
    NSData *jpeg = [[[NSBitmapImageRep alloc] initWithCGImage:out] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.6}];
    return ![[jpeg base64EncodedStringWithOptions:0] writeToFile:@(file) atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        /* A child of the agent that ran before launchd can't reach the window server. The host asks again. */
        mach_port_t server;
        kern_return_t bad = bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &server);
        if (bad) return fprintf(stderr, "the window server isn't there: %d\n", bad), 75;
        if (argc == 2 && !strcmp(argv[1], "--ready")) return listing() ? begin(), 0 : 75;
        if (argc == 3 && !strcmp(argv[1], "--wait")) return wait_for_window(atoi(argv[2]));
        if (argc == 3 && !strcmp(argv[1], "--picture")) return picture(argv[2]);
    }
    setvbuf(stdout, NULL, _IOFBF, 1 << 16);
    /* The guest's display would go to sleep after some minutes without input, and with it all windows on the Mac. Not on the main thread, since powerd may be late. */
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        int (*hold)(CFStringRef, uint32_t, CFStringRef, uint32_t *) = dlsym(dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW), "IOPMAssertionCreateWithName");
        uint32_t held = 0;
        int refused = hold ? hold((__bridge CFStringRef)@"PreventUserIdleDisplaySleep", 255, (__bridge CFStringRef)@"uvm-window", &held) : -1;
        if (refused) fprintf(stderr, "the display may go to sleep: %#x\n", refused);
    });
    menus = dispatch_queue_create("uvm.menus", DISPATCH_QUEUE_SERIAL);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        char line[2048];
        while (fgets(line, sizeof line, stdin)) @autoreleasepool { input(line); }
        exit(0);
    });
    NSString *last = @"", *told = nil;
    fputs("it watches the guest's windows\n", stderr);
    for (;; usleep(16000)) {
        @autoreleasepool {
            NSString *now = listing();
            if ([now isEqual:last]) continue;
            last = now;
            bool first = !told && (told = icon(now));
            flockfile(stdout);
            fputs(now.UTF8String, stdout);
            if (first) fputs(told.UTF8String, stdout);
            fflush(stdout);
            funlockfile(stdout);
            if (first) tell_menus(60);
        }
    }
}

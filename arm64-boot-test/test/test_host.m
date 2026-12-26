/* The host's side of windows, without a VM: this program plays the guest. Cases W5, A2, A3 and W6 of docs/apple-silicon/window-tests.md. Needs a Mac with a screen. */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurfaceRef.h>
#include "../src/ask.h"
#include "../window/host.h"
#include <compression.h>
#include <sys/socket.h>

static int guest, bad;
static NSMutableString *heard;
#define CHECK(what, ...) do { bool ok = (what); printf("%s: ", ok ? "right" : "WRONG"); printf(__VA_ARGS__); puts(""); fflush(stdout); bad += !ok; } while (0)

int ask_open(const char *dir, unsigned cid, unsigned port, const char *json) {
    static int once;
    int s[2];
    if (once++) return -1;
    socketpair(AF_UNIX, SOCK_STREAM, 0, s);
    guest = s[1];
    return s[0];
}
int ask_next(int fd, char *kind, char *data, unsigned size) {
    ssize_t n = read(fd, data, 1000 < size ? 1000 : size - 1);
    *kind = ASK_STDOUT;
    data[n > 0 ? n : 0] = 0;
    return n > 0 ? (int)n : -1;
}
int ask_send(int fd, const char *data, unsigned len) {
    @synchronized (heard) { [heard appendFormat:@"%.*s", (int)len, data]; }
    return 0;
}

static void tell(NSString *s) { (void)!write(guest, s.UTF8String, strlen(s.UTF8String)); }
static NSString *take(void) { @synchronized (heard) { NSString *s = [heard copy]; [heard setString:@""]; return s; } }

/* A screen with the back window green, the front one red and the rest blue. */
static void frame(CGSize points, CGRect back, CGRect front, uint32_t green) {
    double k = 2;
    size_t w = (size_t)(points.width * k), h = (size_t)(points.height * k);
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
    IOSurfaceLock(s, 0, NULL);
    for (size_t y = 0; y < h; y++) {
        uint32_t *row = (uint32_t *)((uint8_t *)IOSurfaceGetBaseAddress(s) + y * IOSurfaceGetBytesPerRow(s));
        for (size_t x = 0; x < w; x++) {
            CGPoint p = {x / k + 0.1, y / k + 0.1};
            row[x] = CGRectContainsPoint(front, p) ? 0xffff0000 : CGRectContainsPoint(back, p) ? green : 0xff0000ff;
        }
    }
    IOSurfaceUnlock(s, 0, NULL);
    windows_frame(s);
    CFRelease(s);
}

/* The guest's own picture of a covered window, in two strips of one color. */
static void pane(int id, size_t w, size_t h, uint32_t color) {
    uint32_t *raw = malloc(w * h * 4);
    uint8_t *packed = malloc(w * h * 4 + 4096);
    for (size_t i = 0; i < w * h; i++) raw[i] = color;
    for (size_t part = 0; part < 2; part++) {
        size_t from = part ? h / 2 : 0, rows = part ? h - h / 2 : h / 2, n = compression_encode_buffer(packed, w * h * 4 + 4096, (uint8_t *)raw, rows * w * 4, NULL, COMPRESSION_LZ4);
        tell([NSString stringWithFormat:@"pane %d %zu %zu %zu %zu %zu %@\n", id, w, h, from, rows, part, [[NSData dataWithBytes:packed length:n] base64EncodedStringWithOptions:0]]);
    }
    free(raw), free(packed);
}

static void counts(NSWindow *w, int out[4]) {
    memset(out, 0, 4 * sizeof *out);
    IOSurfaceRef s = (__bridge IOSurfaceRef)w.contentView.layer.sublayers.lastObject.sublayers.firstObject.contents;
    if (!s) return;
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
    for (size_t y = 5; y < IOSurfaceGetHeight(s); y += 10)
        for (size_t x = 5; x < IOSurfaceGetWidth(s); x += 10) {
            uint32_t v = *(uint32_t *)((uint8_t *)IOSurfaceGetBaseAddress(s) + y * IOSurfaceGetBytesPerRow(s) + x * 4);
            out[v == 0xffff0000 ? 0 : v == 0xff0000ff ? 2 : v == 0xff000000 || !v ? 3 : 1]++;
        }
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
}

static void on_main(void (^b)(void)) { dispatch_sync(dispatch_get_main_queue(), b); }
static NSWindow *titled(NSString *t) {
    for (NSWindow *w in NSApp.windows) if ([w.title isEqual:t]) return w;
    return nil;
}

static bool empty(NSString *t) { return titled(t).contentView.layer.sublayers.lastObject.hidden; }

static void switch_view(void) {
    for (NSMenuItem *m in NSApp.mainMenu.itemArray)
        if ([m.title isEqual:@"VM"]) [NSApp sendAction:m.submenu.itemArray[0].action to:m.submenu.itemArray[0].target from:m.submenu.itemArray[0]];
}

/* A program of ours by the name that the Dock shows. */
static NSRunningApplication *named(NSString *name) {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:[@"io.github.0rg4n1z4t10n.macos-uvm.test." stringByAppendingString:[name stringByReplacingOccurrencesOfString:@" " withString:@"-"]]].firstObject;
}

/* The program with a window of that width that isn't this one. */
static pid_t window_of_another(double width) {
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
        CGRect r;
        if ([w[(id)kCGWindowOwnerPID] intValue] != getpid() && CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r) && fabs(r.size.width - width) < 0.5) return [w[(id)kCGWindowOwnerPID] intValue];
    }
    return 0;
}

static bool window_owned_by(pid_t pid) {
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) if (pid && [w[(id)kCGWindowOwnerPID] intValue] == pid && ![w[(id)kCGWindowLayer] intValue]) return true;
    return false;
}

/* The switch in the Mac's menu bar, which is there in any case. */
static void set_view(void) {
    Class c = NSClassFromString(@"GuestMenus");
    [[c new] performSelector:@selector(switchView:) withObject:nil];
}

static NSString *program;
static NSString *folder;
/* An app folder of that name around a copy of this program, as src/main.m makes them. */
static NSString *itself(NSString *name) {
    if (getenv("UVM_TEST_PROGRAM")) return @(getenv("UVM_TEST_PROGRAM")); /* where macOS can't open an app, as in recovery */
    NSString *contents = [folder stringByAppendingFormat:@"/%@.app/Contents", name], *copy = [contents stringByAppendingString:@"/MacOS/uvm-start"];
    NSDictionary *info = @{@"CFBundleName": name, @"CFBundleDisplayName": name, @"CFBundleExecutable": @"uvm-start", @"CFBundlePackageType": @"APPL", @"NSHighResolutionCapable": @YES,
                           @"CFBundleIdentifier": [@"io.github.0rg4n1z4t10n.macos-uvm.test." stringByAppendingString:[name stringByReplacingOccurrencesOfString:@" " withString:@"-"]]};
    [NSFileManager.defaultManager createDirectoryAtPath:copy.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:[contents stringByAppendingString:@"/Info.plist"] atomically:YES];
    if (![NSFileManager.defaultManager fileExistsAtPath:copy]) [NSFileManager.defaultManager copyItemAtPath:program toPath:copy error:nil];
    return copy;
}

static bool within(double seconds, bool (^what)(void)) {
    for (int i = 0; i < seconds * 10; i++) if (what()) return true; else usleep(100000);
    return what();
}

/* This program only runs the VM: each app, and the whole screen, has one of its own. The first app's is there before the VM. */
static void play_apart(void) {
    __block CGSize p;
    CGRect one = {{100, 100}, {410, 300}}, none = {{-9, -9}, {1, 1}};
    while (!guest) usleep(10000);
    on_main(^{ p = NSScreen.mainScreen.frame.size; });
    sleep(1);
    NSRunningApplication *app = named(@"First App");
    CHECK(app && !app.finishedLaunching && app.activationPolicy == NSApplicationActivationPolicyRegular, "macOS counts the first app's program as starting, so it bounces in the Dock: %s, %s",
          app ? "it runs" : "it doesn't run", app.finishedLaunching ? "has started" : "is starting");
    NSString *lines = [NSString stringWithFormat:@"of 80 1\nicon First%%20App -\nwindows 1 %.0f %.0f\n41 80 0 100 100 410 300 one\n", p.width, p.height];
    tell(lines);
    __block pid_t others = 0;
    CHECK(within(5, ^{ return (bool)(others = window_of_another(410)); }) && others == app.processIdentifier, "its window is there");
    CHECK(within(2, ^{ return (bool)named(@"First App").finishedLaunching; }), "and it no longer bounces");
    on_main(^{ CHECK(NSApp.activationPolicy != NSApplicationActivationPolicyRegular && !titled(@"one"), "this program has no place in the Dock and no window"); });
    for (int i = 0; i < 4; i++) frame(p, one, none, 0xff00ff00), usleep(300000);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    windows_shown(^{ dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    NSString *shown = [NSString stringWithContentsOfFile:@"shown.txt" encoding:NSUTF8StringEncoding error:nil];
    CHECK([shown containsString:@"app 80: windows"] && [shown containsString:@"with its picture"], "it has its picture");
    if (bad) printf("%s\n", shown.UTF8String);
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:@"from the Mac" forType:@"public.utf8-plain-text"];
    [app activateWithOptions:0];
    sleep(2);
    tell(@"clip want t\nclip give t:SGVsbG8=\n");
    sleep(1);
    CHECK(![take() containsString:@"clip"] && [[board dataForType:@"public.utf8-plain-text"] length] == 12, "with the clipboard off, as in a remote session, nothing of it goes either way");
    tell([NSString stringWithFormat:@"of 90 0\nicon Helper -\nwindows 2 %.0f %.0f\n42 90 0 200 200 420 200 helper\n41 80 0 100 100 410 300 one\n", p.width, p.height]);
    sleep(1);
    on_main(^{ CHECK(titled(@"helper").visible && NSApp.activationPolicy != NSApplicationActivationPolicyRegular && !named(@"Helper"), "a window of a program without a Dock icon needs none here"); });
    tell(lines);
    sleep(3);
    take();
    pid_t was = others;
    kill(was, SIGKILL);
    CHECK(within(10, ^{ return (bool)((others = window_of_another(410)) && others != was); }), "a program that is killed comes back with its window");
    sleep(1);
    take();
    on_main(^{ set_view(); });
    CHECK(within(10, ^{ NSRunningApplication *a = named(@"macOS VM"); return (bool)(a.finishedLaunching && window_owned_by(a.processIdentifier)); }), "the whole screen has a program called macOS VM");
    CHECK(within(3, ^{ return (bool)(window_of_another(410) == 0); }), "and the app's window makes room");
    NSString *said = take();
    CHECK([said containsString:@"whole 1\n"], "the guest hears of it: %s", said.UTF8String);
    on_main(^{ set_view(); });
    CHECK(within(5, ^{ return (bool)(!named(@"macOS VM") && window_of_another(410)); }), "then it ends and the window is back");
    said = take();
    CHECK([said containsString:@"whole 0\n"], "the guest hears of that: %s", said.UTF8String);
    tell(@"of 80 1\nicon - -\n");
    CHECK(within(5, ^{ return (bool)!named(@"First App"); }), "the first app's program ends with it");
    printf("%d wrong\n", bad);
    fflush(stdout);
    _exit(bad != 0);
}

static void play(void) {
    pid_t others = 0;
    while (!guest) usleep(10000);
    __block CGSize p;
    on_main(^{ p = NSScreen.mainScreen.frame.size; });
    CGRect back = {{100, 100}, {400, 300}}, front = {{300, 200}, {300, 250}}, none = {{-9, -9}, {1, 1}};
    sleep(1);
    NSString *said = take();
    CHECK([said hasPrefix:@"dock "], "the guest hears where the Dock is: %s", said.UTF8String);
    tell([NSString stringWithFormat:@"windows 1 %.0f %.0f\n1 50 0 100 100 400 300 back\nicon Terminal -\n", p.width, p.height]);
    usleep(300000);
    on_main(^{ CHECK(titled(@"back").visible && empty(@"back"), "a window shows at once, empty"); });
    frame(p, back, (CGRect){{110, 105}, {30, 20}}, 0xff000000);
    usleep(100000);
    on_main(^{ CHECK(empty(@"back"), "a few points of color are no picture yet"); });
    usleep(300000);
    for (int i = 0; i < 4; i++) frame(p, back, none, 0xff00ff00), usleep(300000);
    on_main(^{ CHECK(!empty(@"back"), "then with its picture"); });
    tell(@"pointer 16.0 24.0 4.0 5.0 iVBORw0KGgoAAAANSUhEUgAAACAAAAAwCAYAAABwrHhvAAAAM0lEQVR42u3OIQEAAAwEoetfeovxBoGnq1tKQEBAQEBAQEBAQEBAQEBAQEBAQEBAQGAdeHEJ9KaRLq68AAAAAElFTkSuQmCC\n");
    on_main(^{
        NSRect r = titled(@"back").frame;
        CGWarpMouseCursorPosition(CGPointMake(NSMidX(r) - 5, p.height - NSMidY(r)));
        CGWarpMouseCursorPosition(CGPointMake(NSMidX(r), p.height - NSMidY(r)));
    });
    usleep(500000);
    on_main(^{
        NSCursor *c = NSCursor.currentSystemCursor;
        CHECK(c.hotSpot.x == 4 && c.hotSpot.y == 5 && c.image.size.width == 16 && c.image.size.height == 24, "the Mac's pointer looks like the guest's: %.0f x %.0f, hot spot %.0f %.0f",
              c.image.size.width, c.image.size.height, c.hotSpot.x, c.hotSpot.y);
    });
    tell([NSString stringWithFormat:@"windows 2 %.0f %.0f\n2 50 0 300 200 300 250 front\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    usleep(300000);
    frame(p, back, front, 0xff00ff00);
    usleep(500000);
    on_main(^{
        int n[4];
        counts(titled(@"back"), n);
        CHECK(!n[0] && !n[2] && !n[3] && n[1] == 80 * 60, "the covered window is all its own: %d of the front one, %d its own, %d of the desktop, %d black", n[0], n[1], n[2], n[3]);
    });
    tell([NSString stringWithFormat:@"windows 1 %.0f %.0f\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    for (int i = 0; i < 4; i++) usleep(300000), frame(p, back, none, 0xff00ff00);
    frame(p, back, none, 0xff000000);
    usleep(50000);
    on_main(^{
        int n[4];
        counts(titled(@"back"), n);
        CHECK(!n[3] && n[1] == 80 * 60 && !empty(@"back"), "a window that turns black keeps its picture: %d its own, %d black", n[1], n[3]);
    });
    sleep(5);
    on_main(^{ CHECK(!empty(@"back"), "a window that stays black is black"); });
    frame(p, back, none, 0xff00ff00);
    usleep(300000);
    on_main(^{ CHECK(!empty(@"back"), "its picture is back"); });
    tell([NSString stringWithFormat:@"windows 2 %.0f %.0f\n2 50 0 300 200 300 250 front\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    frame(p, back, front, 0xff00ff00);
    usleep(500000);
    frame(p, back, front, 0xff00ee00);
    usleep(500000);
    on_main(^{
        IOSurfaceRef s = (__bridge IOSurfaceRef)titled(@"back").contentView.layer.sublayers.lastObject.sublayers.firstObject.contents;
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
        const uint8_t *b = IOSurfaceGetBaseAddress(s);
        uint32_t shows = *(const uint32_t *)(b + 20 * IOSurfaceGetBytesPerRow(s) + 80), covered = *(const uint32_t *)(b + 400 * IOSurfaceGetBytesPerRow(s) + 700 * 4);
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        CHECK(shows == 0xff00ee00 && covered == 0xff00ff00, "what shows follows, what is covered stays: %08x %08x", shows, covered);
        CHECK(titled(@"front").windowNumber && [NSApp.orderedWindows indexOfObject:titled(@"front")] < [NSApp.orderedWindows indexOfObject:titled(@"back")], "the order of the windows");
    });
    pane(1, 800, 600, 0x00119922);
    usleep(500000);
    on_main(^{
        IOSurfaceRef s = (__bridge IOSurfaceRef)titled(@"back").contentView.layer.sublayers.lastObject.sublayers.firstObject.contents;
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
        const uint8_t *b = IOSurfaceGetBaseAddress(s);
        uint32_t (^at)(int, int) = ^uint32_t(int x, int y) { return *(const uint32_t *)(b + (size_t)y * IOSurfaceGetBytesPerRow(s) + x * 4); };
        uint32_t shows = at(80, 20), covered = at(700, 400), shadow = at(380, 180);
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        CHECK(shows == 0xff00ee00 && covered == 0xff119922 && shadow == 0xff119922, "the guest's own picture fills what is covered or in a shadow: %08x %08x %08x", shows, covered, shadow);
    });
    take();
    NSString *json = @"menus {\"bar\":[{\"t\":\"Apple\",\"c\":[]},{\"t\":\"Terminal\",\"c\":[{\"t\":\"About Terminal\"},{},{\"t\":\"Hide Terminal\",\"i\":\"hide:\",\"k\":\"H\"},{}]},{\"t\":\"Shell\",\"c\":[{\"t\":\"New "
                      "Window\",\"c\":[{\"t\":\"Basic\",\"k\":\"N\"}]},{\"t\":\"Export Text As\\u2026\",\"k\":\"S\",\"d\":1},{\"t\":\"Next\",\"g\":101,\"m\":1,\"s\":\"\\u2713\"}]}],\"away\":[{\"t\":\"small\",\"n\":7}],\"dock\":[{\"t\":\"New "
                      "Shell\",\"n\":\"2 0\",\"m\":8},{\"t\":\"New Shell with\",\"c\":[{\"t\":\"Basic\",\"n\":\"2 1\"}]},{},{\"t\":\"Same\",\"n\":\"2 14\"},{\"t\":\"Other\",\"n\":\"2 15\",\"m\":10}]}\n";
    tell(json);
    usleep(500000);
    on_main(^{
        NSMenu *bar = NSApp.mainMenu, *shell = [bar itemWithTitle:@"Shell"].submenu, *own = [bar itemWithTitle:@"Terminal"].submenu;
        CHECK(bar.numberOfItems == 3 && own.numberOfItems == 3 && shell.numberOfItems == 3, "the menu bar: %ld, %ld, %ld entries", (long)bar.numberOfItems, (long)own.numberOfItems, (long)shell.numberOfItems);
        NSMenuItem *next = [shell itemWithTitle:@"Next"], *text = [shell itemAtIndex:1], *basic = [[shell itemAtIndex:0].submenu itemAtIndex:0];
        CHECK(next.state == NSControlStateValueOn && [next.keyEquivalent characterAtIndex:0] == NSRightArrowFunctionKey && next.keyEquivalentModifierMask == (NSEventModifierFlagShift | NSEventModifierFlagCommand), "mark and shortcut");
        CHECK(!text.enabled && [text.title isEqual:@"Export Text As\u2026"] && [text.keyEquivalent isEqual:@"s"], "a disabled entry, %s", text.title.UTF8String);
        CHECK([own itemWithTitle:@"Hide Terminal"].target == NSApp, "Hide acts on the Mac's side");
        [basic.menu performActionForItemAtIndex:0];
        [shell performActionForItemAtIndex:2];
        [bar.itemArray[1].submenu.delegate menuWillOpen:shell];
        NSMenu *dock = [(id<NSApplicationDelegate>)NSApp.delegate applicationDockMenu:NSApp];
        NSMutableArray *titles = [NSMutableArray array];
        for (NSMenuItem *i in dock.itemArray) [titles addObject:[NSString stringWithFormat:@"%@%@", i.title, i.state ? @"*" : @""]];
        CHECK([[titles componentsJoinedByString:@" "] isEqual:@"front* back small  New Shell New Shell with  Same Other  Show Whole Screen"], "the Dock's menu: %s", [titles componentsJoinedByString:@" "].UTF8String);
        [dock performActionForItemAtIndex:1];
        [dock performActionForItemAtIndex:4];
        [[dock itemWithTitle:@"New Shell with"].submenu performActionForItemAtIndex:0];
        CHECK([dock itemWithTitle:@"Other"].alternate && [dock itemWithTitle:@"Other"].keyEquivalentModifierMask == NSEventModifierFlagOption, "an entry for the Option key");
    });
    usleep(300000);
    said = take();
    CHECK([said isEqual:@"choose Basic 2 0 0\nchoose Next 2 2\nmenus\nmenus\nraise 1\ndockdo 2 0\ndockdo 2 1\n"], "what the guest hears:\n%s", said.UTF8String);
    tell([json stringByReplacingOccurrencesOfString:@"\"d\":1" withString:@"\"d\":0,\"m\":0"]);
    tell([json stringByReplacingOccurrencesOfString:@"Next" withString:@"Previous"]);
    usleep(500000);
    on_main(^{ CHECK([[NSApp.mainMenu itemWithTitle:@"Shell"].submenu itemWithTitle:@"Previous"] != nil, "a changed menu"); });
    tell([NSString stringWithFormat:@"windows 1 %.0f %.0f\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    usleep(300000);
    frame(p, back, none, 0xff00dd00);
    usleep(500000);
    on_main(^{ CHECK(!titled(@"front").visible && titled(@"back").visible, "a closed window goes"); });
    take();
    tell(@"away 1\n");
    tell([NSString stringWithFormat:@"windows 0 %.0f %.0f\n", p.width, p.height]);
    tell(@"menus {\"bar\":[],\"dock\":[],\"away\":[{\"t\":\"back\",\"n\":1}]}\n");
    sleep(2);
    on_main(^{
        CHECK(titled(@"back").miniaturized, "a window that the guest puts into its Dock goes into the Mac's");
        [titled(@"back") deminiaturize:nil];
    });
    sleep(2);
    said = take();
    CHECK([said containsString:@"raise 1\n"], "taken out of the Dock, the guest hears: %s", said.UTF8String);
    tell([NSString stringWithFormat:@"windows 1 %.0f %.0f\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    usleep(500000);
    frame(p, back, none, 0xff00cc00);
    usleep(500000);
    on_main(^{ CHECK(titled(@"back").visible && !titled(@"back").miniaturized, "and the window is back"); });
    tell(@"away 1\n");
    tell([NSString stringWithFormat:@"windows 0 %.0f %.0f\n", p.width, p.height]);
    sleep(1);
    tell([NSString stringWithFormat:@"windows 1 %.0f %.0f\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    sleep(2);
    on_main(^{ CHECK(!titled(@"back").miniaturized, "a window that the guest takes out itself comes out here too"); });
    take();
    on_main(^{ switch_view(); });
    usleep(500000);
    frame(p, back, none, 0xff00bb00);
    usleep(500000);
    said = take();
    on_main(^{
        NSWindow *w = titled(@"macOS VM");
        CHECK(w.visible && !titled(@"back").visible && [NSApp.mainMenu itemWithTitle:@"VM"].submenu.numberOfItems == 5, "the whole screen in place of the windows, with the program's menus and ours");
        IOSurfaceRef s = (__bridge IOSurfaceRef)w.contentView.layer.sublayers.lastObject.sublayers.firstObject.contents;
        CHECK(s && IOSurfaceGetWidth(s) == (size_t)(p.width * 2) && !empty(@"macOS VM"), "it shows the guest's screen");
        NSRect f = w.frame, in = w.contentView.bounds;
        CGPoint middle = {NSMinX(f) + in.size.width * (300 / p.width), p.height - NSMinY(f) - in.size.height * (1 - 250 / p.height)};
        CGWarpMouseCursorPosition(CGPointMake(middle.x - 9, middle.y));
        CGWarpMouseCursorPosition(middle);
        [w.contentView mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil eventNumber:0
                                                  clickCount:1 pressure:1]];
    });
    usleep(300000);
    CHECK([said containsString:@"whole 1\ndock 0 0 0 0 2\n"], "the guest hears: %s", said.UTF8String);
    said = take();
    double x = 0, y = 0;
    NSRange at = [said rangeOfString:@"mouse 1 0 1 "];
    if (at.length) sscanf(said.UTF8String + at.location, "mouse 1 0 1 %lf %lf", &x, &y);
    CHECK(fabs(x - 300) < 3 && fabs(y - 250) < 3, "a click there, meant for 300 250: %.1f %.1f", x, y);
    tell([NSString stringWithFormat:@"windows 2 %.0f %.0f\n3 50 0 200 150 300 200 new\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    usleep(500000);
    on_main(^{ CHECK(!titled(@"new").visible, "a window that opens then stays inside"); });
    tell(@"bar 30\nbar shows\n");
    usleep(300000);
    on_main(^{ CHECK([NSApp.mainMenu itemWithTitle:@"Window"] != nil && NSApp.mainMenu.numberOfItems == 2, "with a menu bar of the guest's own, the Mac's has only ours"); });
    on_main(^{ switch_view(); });
    usleep(700000);
    said = take();
    on_main(^{
        CHECK(!titled(@"macOS VM").visible && titled(@"back").visible && titled(@"new").visible && NSApp.mainMenu.numberOfItems == 1, "back to the windows, with the new one");
        CHECK([NSApp.orderedWindows indexOfObject:titled(@"new")] < [NSApp.orderedWindows indexOfObject:titled(@"back")], "in the guest's order");
    });
    CHECK([said containsString:@"whole 0\ndock "] && ![said containsString:@"whole 0\ndock 0 0 0 0"], "the guest hears: %s", said.UTF8String);
    tell([NSString stringWithFormat:@"windows 1 %.0f %.0f\n1 50 0 100 100 400 300 back\n", p.width, p.height]);
    usleep(300000);
    tell(@"away 1\n");
    tell([NSString stringWithFormat:@"windows 0 %.0f %.0f\n", p.width, p.height]);
    tell(@"menus {\"bar\":[],\"dock\":[],\"away\":[]}\n");
    sleep(2);
    on_main(^{ CHECK(!titled(@"back").miniaturized, "one that closes there leaves the Dock"); });
    /* Copy and paste, with a clipboard of this test's own making. */
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    on_main(^{ [NSApp activateIgnoringOtherApps:YES]; });
    usleep(300000);
    take();
    tell(@"clip give t:SGVsbG8= h:PGI+SGVsbG88L2I+\n");
    usleep(300000);
    CHECK([[board dataForType:@"public.utf8-plain-text"] length] == 5 && [[board dataForType:@"public.html"] length] == 12, "what the guest copies is on the clipboard");
    CHECK(![take() containsString:@"clip offer"], "and isn't offered to the guest again");
    [board clearContents];
    [board setString:@"from the Mac" forType:@"public.utf8-plain-text"];
    usleep(800000);
    said = take();
    CHECK([said containsString:@"clip offer t\n"] && ![said containsString:@"data"], "the guest hears only that there is text: %s", said.UTF8String);
    tell(@"clip want t\n");
    usleep(300000);
    said = take();
    CHECK([said containsString:@"clip data t ZnJvbSB0aGUgTWFj\n"], "and gets it when something pastes: %s", said.UTF8String);
    [board clearContents];
    [board setString:@"a password" forType:@"public.utf8-plain-text"];
    [board setString:@"" forType:@"org.nspasteboard.ConcealedType"];
    usleep(800000);
    tell(@"clip want t\n");
    usleep(300000);
    said = take();
    CHECK([said containsString:@"clip none\n"] && [said containsString:@"clip data t \n"], "nothing of a password: %s", said.UTF8String);
    [board clearContents];
    tell(@"bar 10\n");
    usleep(200000);
    NSString *shape = @"iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEElEQVR4nGP4DwQMIABjAABXugf5rJioLAAAAABJRU5ErkJggg==";
    tell([NSString stringWithFormat:@"windows 3 %.0f %.0f\n6 50 8 120 80 100 60 question\n5 50 101 150 60 120 90 menu\n1 50 0 100 10 400 300 back\nmask 5 %@\n", p.width, p.height, shape]);
    usleep(900000);
    on_main(^{
        NSScreen *s = NSScreen.screens.firstObject;
        CHECK(fabs(NSMaxY(titled(@"back").frame) - NSMaxY(s.visibleFrame)) < 1.5, "a window at the guest's menu bar is right below the Mac's: %.0f and %.0f", NSMaxY(titled(@"back").frame), NSMaxY(s.visibleFrame));
        CHECK(titled(@"menu").contentView.layer.mask.contents && titled(@"menu").hidesOnDeactivate, "a menu has the shape that the guest tells");
        CHECK(titled(@"question").level == NSNormalWindowLevel && titled(@"menu").level > NSNormalWindowLevel, "only a menu lies above other programs");
        CHECK([NSApp.orderedWindows indexOfObject:titled(@"question")] < [NSApp.orderedWindows indexOfObject:titled(@"back")], "a dialog is in front of its window");
    });
    take();
    on_main(^{ [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp]; });
    usleep(200000);
    said = take();
    CHECK([said containsString:@"leave\n"], "the guest hears that another program is in front");
    /* Tabs: windows of one program that take each other's place. */
    NSString *list = [NSString stringWithFormat:@"windows 1 %.0f %.0f\n", p.width, p.height];
    __block NSWindow *kept;
    tell([list stringByAppendingString:@"11 60 0 100 100 400 300 first\n"]);
    usleep(500000);
    on_main(^{ kept = titled(@"first"); CHECK(kept.visible, "a window with tabs"); });
    tell([list stringByAppendingString:@"12 60 0 100 100 400 310 second\n"]);
    usleep(400000);
    on_main(^{ CHECK(kept.visible && [kept.title isEqual:@"second"] && titled(@"second") == kept, "another tab shows in the same window"); });
    tell([NSString stringWithFormat:@"windows 2 %.0f %.0f\n13 60 0 100 100 400 310 third\n12 60 0 100 100 400 310 second\n", p.width, p.height]);
    usleep(60000);
    tell([list stringByAppendingString:@"13 60 0 100 100 400 310 third\n"]);
    usleep(500000);
    on_main(^{ CHECK(kept.visible && titled(@"third") == kept, "so does one that was there for a moment before the old one went"); });
    tell([list stringByAppendingString:@"17 60 0 117 100 365 310 narrow\n"]);
    usleep(500000);
    on_main(^{ CHECK(kept.visible && titled(@"narrow") == kept && fabs(kept.frame.size.width - 365) < 1, "and one that is a little narrower, as after a full screen"); });
    tell([NSString stringWithFormat:@"windows 0 %.0f %.0f\n", p.width, p.height]);
    usleep(50000);
    tell([list stringByAppendingString:@"14 60 0 100 100 400 310 fourth\n"]);
    usleep(500000);
    on_main(^{ CHECK(kept.visible && titled(@"fourth") == kept, "and one that comes a moment after"); });
    tell([NSString stringWithFormat:@"windows 3 %.0f %.0f\n14 60 0 100 100 400 310 fourth\n16 61 0 200 200 300 250 other\n15 60 0 100 100 400 310 fifth\n", p.width, p.height]);
    usleep(900000);
    on_main(^{ CHECK(titled(@"fourth") == kept && titled(@"fifth").visible && titled(@"other").visible, "a second window at the same place is one of its own"); });
    take();
    on_main(^{ [titled(@"other") makeKeyAndOrderFront:nil]; });
    usleep(400000);
    said = take();
    CHECK([said containsString:@"raise 16\n"], "a window picked on the Mac comes to the front in the guest: %s", said.UTF8String);
    on_main(^{ [kept makeKeyAndOrderFront:nil]; });
    usleep(400000);
    take();
    on_main(^{
        NSEvent *(^key)(unsigned short, NSUInteger) = ^NSEvent *(unsigned short code, NSUInteger held) {
            return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:held timestamp:0 windowNumber:kept.windowNumber context:nil characters:@"x" charactersIgnoringModifiers:@"x"
                                   isARepeat:NO keyCode:code];
        };
        CHECK([kept.contentView performKeyEquivalent:key(50, NSEventModifierFlagCommand)] && [kept.contentView performKeyEquivalent:key(123, 0)], "the window takes Cmd+` and an arrow");
    });
    usleep(200000);
    said = take();
    CHECK([said containsString:@"raise 15\n"] && [said containsString:@"key 123 1 0\n"] && ![said containsString:@"key 50"], "the guest hears: %s", said.UTF8String);
    tell([NSString stringWithFormat:@"windows 0 %.0f %.0f\n", p.width, p.height]);
    usleep(500000);
    on_main(^{ CHECK(!kept.visible, "the last one closes"); });
    /* A second app gets a program of its own. */
    take();
    tell([NSString stringWithFormat:@"of 60 1\nicon Tabs -\n%@21 60 0 100 100 400 300 tabs\n", list]);
    tell(@"of 70 1\nicon Second%20App -\n");
    CHECK(within(8, ^{ return (bool)named(@"Second App"); }), "macOS starts it out of its folder");
    sleep(1);
    CHECK(named(@"Second App") && !named(@"Second App").finishedLaunching, "it bounces as long as it has no window");
    tell([NSString stringWithFormat:@"windows 2 %.0f %.0f\n31 70 0 300 200 310 260 second app\n21 60 0 100 100 400 300 tabs\n", p.width, p.height]);
    for (int i = 0; i < 100 && !(others = window_of_another(310)); i++) usleep(100000);
    CHECK(others, "its window belongs to program %d and not to %d", others, getpid());
    on_main(^{ CHECK(titled(@"tabs").visible && !titled(@"second app"), "and isn't one of this program's"); });
    sleep(1);
    CHECK(named(@"Second App").finishedLaunching, "it no longer bounces");
    NSPasteboard *mac = NSPasteboard.generalPasteboard;
    [mac clearContents];
    [mac setString:@"from the Mac" forType:@"public.utf8-plain-text"];
    take();
    [named(@"Second App") activateWithOptions:0];
    sleep(1);
    printf("the second app's program is %s and says of the clipboard: %s\n", named(@"Second App").active ? "active" : "not active", [take() containsString:@"clip offer t"] ? "there is text" : "nothing");
    tell(@"of 70 1\nmenus {\"bar\":[],\"dock\":[],\"away\":[]}\n");
    on_main(^{ [titled(@"tabs") makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; });
    usleep(500000);
    said = take();
    CHECK([said containsString:@"raise 21\n"], "a window of the first app, picked on the Mac: %s", said.UTF8String);
    tell(@"of 70 1\nicon - -\n");
    sleep(1);
    CHECK(!window_of_another(310) && kill(others, 0), "it ends with its app");
    tell([NSString stringWithFormat:@"windows 0 %.0f %.0f\nicon - -\n", p.width, p.height]);
    sleep(1);
    on_main(^{ CHECK(![NSApp.mainMenu itemWithTitle:@"Window"], "the last app's menus stay for a moment"); });
    sleep(2);
    on_main(^{ CHECK([NSApp.mainMenu itemWithTitle:@"Window"] != nil, "then ours"); });
    printf("%d wrong\n", bad);
    fflush(stdout);
    _exit(bad != 0);
}

static void said(double at, const char *text, bool picture) { printf("said at %.0f%s: %s\n", at, picture ? ", a picture" : "", text); }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 4 && !strcmp(argv[1], "--app")) return windows_for_app(argv[2], atoi(argv[3]));
        bool apart = argc == 2 && !strcmp(argv[1], "--apart");
        program = @(realpath(argv[0], NULL));
        folder = [NSTemporaryDirectory() stringByAppendingFormat:@"uvm-test-%d", getpid()];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        chdir(folder.fileSystemRepresentation);
        windows_folder = itself;
        heard = [NSMutableString string];
        signal(SIGALRM, SIG_DFL);
        alarm(150);
        if (apart) {
            setenv("UVM_CLIPBOARD", "0", 1);
            windows_apart = true;
            NSString *path = [NSTemporaryDirectory() stringByAppendingFormat:@"uvm-%d-first", getpid()], *app = itself(@"First App").stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
            if (!getenv("UVM_TEST_PROGRAM")) {
                NSTask *t = [NSTask new];
                t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
                t.arguments = @[@"-n", app, @"--args", @"--app", path, [NSString stringWithFormat:@"%d", getpid()]];
                [t launchAndReturnError:nil];
                [t waitUntilExit];
                CHECK(!t.terminationStatus, "open starts the first app's program: %d", t.terminationStatus);
                windows_first = strdup(path.fileSystemRepresentation);
            }
        }
        windows_said = said;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ apart ? play_apart() : play(); });
        windows_run("/tmp", "helper");
    }
}

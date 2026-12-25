#include "host.h"
#include "../src/ask.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <IOSurface/IOSurfaceRef.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>

static int channel = -1; /* only used on the queue of what goes to the guest */
static dispatch_queue_t sender;
static IOSurfaceRef screen;
static CGSize points; /* the guest's screen, as its programs count it */
static NSMutableDictionary<NSNumber *, NSWindow *> *windows;
static NSRect home; /* the screen that stands for the guest's; a window has the same place on both */

static NSRect here(CGRect r) { return NSMakeRect(NSMinX(home) + r.origin.x, NSMaxY(home) - CGRectGetMaxY(r), r.size.width, r.size.height); }

static void say(NSString *line) {
    dispatch_async(sender, ^{ if (channel >= 0) ask_send(channel, line.UTF8String, (unsigned)strlen(line.UTF8String)); });
}

static const struct { unsigned short code; NSEventModifierFlags flag; } modifiers[] = {
    {54, NSEventModifierFlagCommand}, {55, NSEventModifierFlagCommand}, {56, NSEventModifierFlagShift}, {60, NSEventModifierFlagShift},
    {58, NSEventModifierFlagOption}, {61, NSEventModifierFlagOption}, {59, NSEventModifierFlagControl}, {62, NSEventModifierFlagControl}};
#define MODIFIERS (sizeof modifiers / sizeof *modifiers)

@interface GuestView : NSView
@property CGRect guest; /* in points of the guest's screen, from its top left corner */
@end

@implementation GuestView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

/* The layer holds the whole screen, moved so that the guest's window shows. */
- (void)show {
    if (!screen || !points.width) return;
    CALayer *whole = self.layer.sublayers.firstObject;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    whole.frame = CGRectMake(-_guest.origin.x, CGRectGetMaxY(_guest) - points.height, points.width, points.height);
    whole.contents = (__bridge id)screen;
    [CATransaction commit];
}

- (void)mouse:(NSEvent *)e as:(CGEventType)type {
    NSPoint m = NSEvent.mouseLocation;
    say([NSString stringWithFormat:@"mouse %d %ld %ld %.1f %.1f %lu\n", (int)type, (long)e.buttonNumber, type == kCGEventMouseMoved ? 0 : (long)e.clickCount, m.x - NSMinX(home),
         NSMaxY(home) - m.y, (unsigned long)e.modifierFlags]);
}

- (void)mouseDown:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseDown]; }
- (void)mouseUp:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseUp]; }
- (void)mouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseDragged]; }
- (void)mouseMoved:(NSEvent *)e { [self mouse:e as:kCGEventMouseMoved]; }
- (void)rightMouseDown:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseDown]; }
- (void)rightMouseUp:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseUp]; }
- (void)rightMouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseDragged]; }
- (void)otherMouseDown:(NSEvent *)e { [self mouse:e as:kCGEventOtherMouseDown]; }
- (void)otherMouseUp:(NSEvent *)e { [self mouse:e as:kCGEventOtherMouseUp]; }
- (void)otherMouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventOtherMouseDragged]; }
- (void)scrollWheel:(NSEvent *)e {
    NSPoint m = NSEvent.mouseLocation;
    double k = e.hasPreciseScrollingDeltas ? 1 : 10;
    say([NSString stringWithFormat:@"scroll %.1f %.1f %.1f %.1f\n", m.x - NSMinX(home), NSMaxY(home) - m.y, e.scrollingDeltaX * k, e.scrollingDeltaY * k]);
}
- (void)key:(NSEvent *)e down:(int)down { say([NSString stringWithFormat:@"key %d %d %lu\n", e.keyCode, down, (unsigned long)e.modifierFlags]); }
- (void)keyDown:(NSEvent *)e { [self key:e down:e.isARepeat ? 2 : 1]; }
- (void)keyUp:(NSEvent *)e { [self key:e down:0]; }
- (void)flagsChanged:(NSEvent *)e {
    for (size_t i = 0; i < MODIFIERS; i++)
        if (modifiers[i].code == e.keyCode) [self key:e down:(e.modifierFlags & modifiers[i].flag) != 0];
}
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if (!self.window.isKeyWindow || e.type != NSEventTypeKeyDown || !(e.modifierFlags & NSEventModifierFlagCommand)) return NO;
    [self key:e down:1];
    [self key:e down:0];
    return YES;
}

- (void)updateTrackingAreas {
    for (NSTrackingArea *a in self.trackingAreas) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
    [super updateTrackingAreas];
}
@end

@interface GuestWindow : NSWindow
@end
@implementation GuestWindow
- (BOOL)canBecomeKeyWindow { return self.level == NSNormalWindowLevel; }
- (BOOL)canBecomeMainWindow { return self.level == NSNormalWindowLevel; }
/* A key held while another program takes over would stay down in the guest. */
- (void)resignKeyWindow {
    [super resignKeyWindow];
    for (size_t i = 0; i < MODIFIERS; i++) say([NSString stringWithFormat:@"key %d 0 0\n", modifiers[i].code]);
}
@end

static NSWindow *new_window(CGRect r, int layer) {
    GuestWindow *w = [[GuestWindow alloc] initWithContentRect:here(r) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    GuestView *v = [[GuestView alloc] initWithFrame:NSMakeRect(0, 0, r.size.width, r.size.height)];
    v.layer = [CALayer layer];
    v.wantsLayer = YES;
    [v.layer addSublayer:[CALayer layer]];
    v.layer.masksToBounds = YES;
    v.layer.backgroundColor = NSColor.blackColor.CGColor;
    if (!layer) v.layer.cornerRadius = 10;
    w.contentView = v;
    [w makeFirstResponder:v];
    w.opaque = NO;
    w.backgroundColor = NSColor.clearColor;
    w.ignoresMouseEvents = NO;
    w.hasShadow = YES;
    w.releasedWhenClosed = NO;
    w.level = layer ? NSPopUpMenuWindowLevel : NSNormalWindowLevel;
    return w;
}

static void take_list(NSArray<NSString *> *lines, CGSize size) {
    static bool any;
    static NSArray<NSNumber *> *order;
    NSMutableArray<NSNumber *> *normal = [NSMutableArray array]; /* front to back */
    points = size;
    NSMutableSet *left = [NSMutableSet setWithArray:windows.allKeys];
    for (NSString *l in lines.reverseObjectEnumerator) {
        int id, pid, layer, used = 0;
        double x, y, w, h;
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf %n", &id, &pid, &layer, &x, &y, &w, &h, &used) < 7 || w < 2 || h < 2) continue;
        CGRect r = CGRectMake(x, y, w, h);
        NSWindow *win = windows[@(id)];
        [left removeObject:@(id)];
        if (!layer) [normal insertObject:@(id) atIndex:0];
        if (!win) {
            win = windows[@(id)] = new_window(r, layer);
            if (!any) any = true, NSApp.activationPolicy = NSApplicationActivationPolicyRegular, [NSApp activateIgnoringOtherApps:YES];
            [win orderFrontRegardless];
            if (!layer) [win makeKeyWindow];
            printf("window %d of the guest, layer %d, %.0f x %.0f at %.0f %.0f\n", id, layer, w, h, x, y);
        }
        if (!NSEqualRects(win.frame, here(r))) {
            bool resized = !CGSizeEqualToSize(win.frame.size, r.size);
            [win setFrame:here(r) display:NO];
            if (resized) [win invalidateShadow];
        }
        GuestView *v = (GuestView *)win.contentView;
        v.guest = r;
        win.title = @(l.UTF8String + used).stringByRemovingPercentEncoding ?: @"";
        [v show];
    }
    for (NSNumber *id in left) {
        [windows[id] close];
        [windows removeObjectForKey:id];
    }
    /* A click goes to whatever the guest has at that place, so both sides need the same order. */
    if ([normal isEqual:order]) return;
    order = normal;
    if (normal.count && NSApp.isActive) [windows[normal[0]] makeKeyAndOrderFront:nil];
    for (NSUInteger i = 1; i < normal.count; i++) [windows[normal[i]] orderWindow:NSWindowBelow relativeTo:windows[normal[i - 1]].windowNumber];
}

static void *talk(void *arg) {
    char **a = arg, kind;
    static char data[1 << 16];
    NSString *json = [NSString stringWithFormat:@"{\"op\":\"exec\",\"argv\":[\"%s\"]}", a[1]];
    NSMutableString *text = [NSMutableString string];
    for (int n;;) {
        int fd;
        while ((fd = ask_open(a[0], 3, 7070, json.UTF8String)) < 0) usleep(100000);
        dispatch_sync(sender, ^{ channel = fd; });
        while ((n = ask_next(fd, &kind, data, sizeof data)) >= 0) {
            @autoreleasepool {
                if (kind == ASK_EXIT) break;
                if (kind != ASK_STDOUT) {
                    printf("uvm-window: %s\n", data);
                    continue;
                }
                [text appendString:@(data) ?: @""];
                double w, h;
                for (int count = 0, used = 0; sscanf(text.UTF8String, "windows %d %lf %lf\n%n", &count, &w, &h, &used) == 3 && used;) {
                    NSArray *lines = [text componentsSeparatedByString:@"\n"];
                    if ((int)lines.count < count + 2) break;
                    NSArray *list = [lines subarrayWithRange:NSMakeRange(1, (NSUInteger)count)];
                    dispatch_async(dispatch_get_main_queue(), ^{ take_list(list, CGSizeMake(w, h)); });
                    [text setString:[[lines subarrayWithRange:NSMakeRange((NSUInteger)count + 1, lines.count - (NSUInteger)count - 1)] componentsJoinedByString:@"\n"]];
                    used = 0;
                }
            }
        }
        dispatch_sync(sender, ^{ channel = -1; });
        close(fd);
        [text setString:@""];
        usleep(100000);
    }
    return NULL;
}

/* Only the newest frame matters, so a busy main thread gets one block and not one for each. */
void windows_frame(void *surface) {
    static _Atomic(void *) next;
    void *older = atomic_exchange(&next, (void *)CFRetain(surface));
    if (older) {
        CFRelease(older);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            IOSurfaceRef s = atomic_exchange(&next, NULL);
            if (!s) return;
            if (screen) CFRelease(screen);
            screen = s;
            for (NSWindow *w in windows.allValues) [(GuestView *)w.contentView show];
        }
    });
}

/* Quit in the Dock ends the VM as TERM does. */
@interface Quit : NSObject <NSApplicationDelegate>
@end
@implementation Quit
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)a {
    kill(getpid(), SIGTERM);
    return NSTerminateCancel;
}
@end

void windows_run(const char *vsock_dir, const char *helper) {
    static char *args[2];
    static Quit *quit;
    args[0] = strdup(vsock_dir);
    args[1] = strdup(helper);
    windows = [NSMutableDictionary dictionary];
    sender = dispatch_queue_create("uvm.input", DISPATCH_QUEUE_SERIAL);
    home = NSScreen.mainScreen.frame;
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    app.delegate = quit = [Quit new];
    pthread_t t;
    pthread_create(&t, NULL, talk, args);
    [app run];
}

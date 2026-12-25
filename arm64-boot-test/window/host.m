#include "host.h"
#include "../src/ask.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <IOSurface/IOSurfaceRef.h>
#include <pthread.h>

static int channel = -1;
static IOSurfaceRef screen;
static CGSize points; /* the guest's screen, as its programs count it */
static NSMutableDictionary<NSNumber *, NSWindow *> *windows;
/* While the button is down, the pointer moves in the guest as far as it does here. When the guest moves its window with it, ours follows. */
static bool pressed;
static NSPoint pressed_at;
static CGPoint pressed_there;

static void say(NSString *line) {
    const char *s = line.UTF8String;
    if (channel >= 0) ask_send(channel, s, (unsigned)strlen(s));
}

@interface GuestView : NSView
@property CGRect guest; /* in points of the guest's screen, from its top left corner */
@end

@implementation GuestView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

/* The whole screen lies behind the window, moved so that the guest's window shows. */
- (void)show {
    if (!screen || !points.width) return;
    CALayer *whole = self.layer.sublayers.firstObject;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    whole.frame = CGRectMake(-_guest.origin.x, CGRectGetMaxY(_guest) - points.height, points.width, points.height);
    whole.contents = (__bridge id)screen;
    [CATransaction commit];
}

- (CGPoint)place:(NSEvent *)e {
    if (pressed && e.type != NSEventTypeLeftMouseDown) {
        NSPoint now = NSEvent.mouseLocation;
        return CGPointMake(pressed_there.x + now.x - pressed_at.x, pressed_there.y - now.y + pressed_at.y);
    }
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    return CGPointMake(_guest.origin.x + p.x, CGRectGetMaxY(_guest) - p.y);
}

- (void)mouse:(NSEvent *)e as:(CGEventType)type {
    CGPoint p = [self place:e];
    say([NSString stringWithFormat:@"mouse %d %ld %ld %.1f %.1f %lu\n", (int)type, (long)e.buttonNumber, type == kCGEventMouseMoved ? 0 : (long)e.clickCount, p.x, p.y, (unsigned long)e.modifierFlags]);
}

- (void)mouseDown:(NSEvent *)e {
    pressed = true;
    pressed_at = NSEvent.mouseLocation;
    pressed_there = [self place:e];
    [self mouse:e as:kCGEventLeftMouseDown];
}
- (void)mouseUp:(NSEvent *)e {
    [self mouse:e as:kCGEventLeftMouseUp];
    pressed = false;
}
- (void)mouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseDragged]; }
- (void)mouseMoved:(NSEvent *)e { [self mouse:e as:kCGEventMouseMoved]; }
- (void)rightMouseDown:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseDown]; }
- (void)rightMouseUp:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseUp]; }
- (void)scrollWheel:(NSEvent *)e {
    CGPoint p = [self place:e];
    double k = e.hasPreciseScrollingDeltas ? 1 : 10;
    say([NSString stringWithFormat:@"scroll %.1f %.1f %.1f %.1f\n", p.x, p.y, e.scrollingDeltaX * k, e.scrollingDeltaY * k]);
}
- (void)key:(NSEvent *)e down:(int)down { say([NSString stringWithFormat:@"key %d %d %lu\n", e.keyCode, down, (unsigned long)e.modifierFlags]); }
- (void)keyDown:(NSEvent *)e { [self key:e down:1]; }
- (void)keyUp:(NSEvent *)e { [self key:e down:0]; }
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if (!self.window.isKeyWindow || e.type != NSEventTypeKeyDown) return NO;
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
@end

static NSWindow *new_window(CGRect r, int layer) {
    GuestWindow *w = [[GuestWindow alloc] initWithContentRect:NSMakeRect(0, 0, r.size.width, r.size.height) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable
                                                      backing:NSBackingStoreBuffered defer:NO];
    GuestView *v = [[GuestView alloc] initWithFrame:w.contentView.bounds];
    v.layer = [CALayer layer];
    v.wantsLayer = YES;
    [v.layer addSublayer:[CALayer layer]];
    v.layer.masksToBounds = YES;
    if (!layer) v.layer.cornerRadius = 10;
    w.contentView = v;
    w.opaque = NO;
    w.backgroundColor = NSColor.clearColor;
    w.hasShadow = YES;
    w.releasedWhenClosed = NO;
    w.level = layer ? NSPopUpMenuWindowLevel : NSNormalWindowLevel;
    return w;
}

/* Where a guest's window goes on this Mac: the first ones in the middle, menus and sheets where they are relative to the window behind them. */
static NSPoint place_of(CGRect r, NSWindow *behind) {
    if (behind) {
        CGRect b = ((GuestView *)behind.contentView).guest;
        return NSMakePoint(behind.frame.origin.x + r.origin.x - b.origin.x, NSMaxY(behind.frame) - (r.origin.y - b.origin.y) - r.size.height);
    }
    NSRect s = NSScreen.mainScreen.visibleFrame;
    return NSMakePoint(NSMidX(s) - r.size.width / 2, NSMidY(s) - r.size.height / 2);
}

static void take_list(NSArray<NSString *> *lines, CGSize size) {
    static bool any;
    points = size;
    NSMutableSet *left = [NSMutableSet setWithArray:windows.allKeys];
    NSWindow *behind = nil;
    for (NSString *l in lines.reverseObjectEnumerator) {
        int id, pid, layer, used = 0;
        double x, y, w, h;
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf %n", &id, &pid, &layer, &x, &y, &w, &h, &used) < 7) continue;
        if (layer < 0 || layer == 24 || layer == 25 || w < 2 || h < 2) continue;
        CGRect r = CGRectMake(x, y, w, h);
        NSWindow *win = windows[@(id)];
        [left removeObject:@(id)];
        if (!win) {
            win = windows[@(id)] = new_window(r, layer);
            [win setFrameOrigin:place_of(r, layer ? behind : nil)];
            [win orderFront:nil];
            if (!layer) [win makeKeyWindow];
            if (!any) any = true, NSApp.activationPolicy = NSApplicationActivationPolicyRegular, [NSApp activateIgnoringOtherApps:YES];
            printf("window %d of the guest, layer %d, %.0f x %.0f\n", id, layer, w, h);
        }
        GuestView *v = (GuestView *)win.contentView;
        if (!CGSizeEqualToSize(v.guest.size, r.size)) {
            NSRect f = win.frame;
            [win setFrame:NSMakeRect(f.origin.x, NSMaxY(f) - h, w, h) display:NO];
            [win invalidateShadow];
        } else if (pressed && !layer) {
            [win setFrameOrigin:NSMakePoint(win.frame.origin.x + r.origin.x - v.guest.origin.x, win.frame.origin.y - r.origin.y + v.guest.origin.y)];
        }
        v.guest = r;
        NSData *title = [NSData dataWithBytes:l.UTF8String + used length:strlen(l.UTF8String) - (size_t)used];
        win.title = [[NSString alloc] initWithData:title encoding:NSUTF8StringEncoding] ?: @"";
        [v show];
        if (!layer) behind = win;
    }
    for (NSNumber *id in left) {
        [windows[id] close];
        [windows removeObjectForKey:id];
    }
}

static void *talk(void *arg) {
    char **a = arg, kind;
    static char data[1 << 16];
    NSString *json = [NSString stringWithFormat:@"{\"op\":\"exec\",\"argv\":[\"%s\"]}", a[1]];
    NSMutableString *text = [NSMutableString string];
    for (int n;;) {
        while ((channel = ask_open(a[0], 3, 7070, json.UTF8String)) < 0) usleep(100000);
        while ((n = ask_next(channel, &kind, data, sizeof data)) >= 0) {
            @autoreleasepool {
                if (kind == ASK_EXIT) break;
                if (kind != ASK_STDOUT) continue;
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
        close(channel);
        channel = -1;
        [text setString:@""];
        usleep(100000);
    }
    return NULL;
}

void windows_frame(void *surface) {
    IOSurfaceRef s = surface;
    CFRetain(s);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (screen) CFRelease(screen);
        screen = s;
        for (NSWindow *w in windows.allValues) [(GuestView *)w.contentView show];
    });
}

void windows_run(const char *vsock_dir, const char *helper) {
    static char *args[2];
    args[0] = strdup(vsock_dir);
    args[1] = strdup(helper);
    windows = [NSMutableDictionary dictionary];
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    pthread_t t;
    pthread_create(&t, NULL, talk, args);
    [app run];
}

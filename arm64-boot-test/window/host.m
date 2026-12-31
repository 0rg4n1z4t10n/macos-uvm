#include "host.h"
#include "../src/ask.h"
#include "../pci/quick.h"
#include <servers/bootstrap.h>
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include "cover.h"
#include "keys.h"
#include "../src/stamp.h"
#include "place.h"
#include <IOSurface/IOSurfaceRef.h>
#include <compression.h>
#include <dlfcn.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>

static int channel = -1; /* only used on the queue of what goes to the guest */
static dispatch_queue_t sender;
static IOSurfaceRef screen;
static CGSize points; /* the guest's screen, as its programs count it */
static NSMutableDictionary<NSNumber *, NSWindow *> *windows;
static NSRect home; /* the screen that stands for the guest's; a window has the same place on both */

static NSArray<NSNumber *> *order; /* the guest's normal windows, front to back, as far as this program shows them */
static int front_window; /* the first of all of them */
static NSArray<NSDictionary *> *away; /* those in its Dock: t is the title, n the number */
static NSArray<NSDictionary *> *own_entries; /* the program's own part of its Dock menu, as window/dock.h has it */
static int pointer_moves;
static NSCursor *pointer; /* the guest's, once it has told of one */
static bool pointer_told; /* by its own program. The card then has nothing to say about it: it only hears that the pointer is hidden */

/* What happened to the windows, for windows_shown. Only on the main thread. */
static NSMutableArray<NSString *> *events;
static void note(NSString *what) {
    static double since;
    double now = CFAbsoluteTimeGetCurrent();
    if (!events) events = [NSMutableArray array], since = now;
    if (events.count > 400) [events removeObjectsInRange:NSMakeRange(0, 100)];
    [events addObject:[NSString stringWithFormat:@"%.3f %@", now - since, what]];
}

static double guest_bar = -1; /* what the guest keeps free at the top for its menu bar, less than 0 until it has told */
static CGSize beside_dock; /* what the Mac's Dock took from the guest's windows when the guest first heard of it */
static void fit_screen(void);
static bool one_full; /* a window of the guest has a full screen of its own, and shows */

static NSScreen *home_screen(void) {
    for (NSScreen *s in NSScreen.screens) if (NSEqualRects(s.frame, home)) return s;
    return NSScreen.mainScreen;
}

/* The guest's screen moves up or down so that its windows can go right up to the Mac's menu bar, or to the top edge of a full screen. */
static NSRect here(CGRect r) {
    static double full_top;
    NSScreen *s = home_screen();
    double top = one_full ? full_top : s ? NSMaxY(s.frame) - NSMaxY(s.visibleFrame) : guest_bar;
    if (one_full && NSApp.keyWindow.styleMask & NSWindowStyleMaskFullScreen) top = full_top = NSMaxY(s.frame) - NSMaxY(NSApp.keyWindow.frame);
    double up = guest_bar < 0 ? 0 : guest_bar - top;
    return NSMakeRect(NSMinX(home) + r.origin.x, NSMaxY(home) - CGRectGetMaxY(r) + up, r.size.width, r.size.height);
}

static pid_t mine; /* the guest's app that this program is for, if another one runs the VM (apps.h) */
static int parent = -1;
static bool first_of_all; /* it was there before the VM */

static void say_to_guest(NSString *line) {
    dispatch_async(sender, ^{
        const char *s = line.UTF8String;
        for (size_t left = strlen(s), n; left && channel >= 0; left -= n, s += n) n = left < 32768 ? left : 32768, ask_send(channel, s, (unsigned)n);
    });
}

static pid_t own_app; /* the guest's app that this program shows if it runs the VM, -1 for none */
/* These mean the app whose windows are here, which needn't be in front in the guest. */
static void say(NSString *line) {
    static const char *const to_app[] = {"choose ", "dockdo ", "quit", "reopen", "menus"};
    pid_t app = mine ?: own_app;
    if (app < 0) app = 0;
    for (int i = 0; app && i < 5; i++) if ([line hasPrefix:@(to_app[i])]) line = [NSString stringWithFormat:@"for %d %@", app, line], app = 0;
    if (!mine) return say_to_guest(line);
    dispatch_async(sender, ^{ (void)!write(parent, line.UTF8String, strlen(line.UTF8String)); });
}

void (*windows_said)(double at, const char *text, bool picture);
void (*windows_ready)(void);
/* For the log of the times. */
static void said_at(double at, bool picture, NSString *text) {
    if (mine) say([NSString stringWithFormat:@"mac said %.3f %d %@\n", at, picture, text]);
    else if (windows_said) windows_said(at, text.UTF8String, picture);
}

static const struct { unsigned short code; NSEventModifierFlags flag; } modifiers[] = {
    {54, NSEventModifierFlagCommand}, {55, NSEventModifierFlagCommand}, {56, NSEventModifierFlagShift}, {60, NSEventModifierFlagShift},
    {58, NSEventModifierFlagOption}, {61, NSEventModifierFlagOption}, {59, NSEventModifierFlagControl}, {62, NSEventModifierFlagControl}};
#define MODIFIERS (sizeof modifiers / sizeof *modifiers)

#include "clip_host.h"
static void fill_vm_item(void);

/* The program's menus in the Mac's menu bar. What is chosen goes to the guest, except hiding: the Mac hides this program as it does any other. */
@interface GuestMenus : NSObject <NSMenuDelegate>
@end
static GuestMenus *menus;
static NSMutableArray<NSMenuItem *> *local_entries; /* entries that act on the Mac's side */
@class GuestView, Beside;
static bool next_window_key(NSEvent *e);
static void next_window(NSEvent *e);
static void present(GuestView *v), wear_icon(void), arrange(void), tell_dock(void), give_layers(GuestView *v, bool filled);

void (*windows_resize)(int, int);
static bool guest_draws_bar; /* the guest's own menu bar is on its screen */
static bool whole_always; /* the whole screen from the start, for a whole system and not one app */
static bool whole_on; /* the guest's whole screen shows, as window/whole.h has it */
static NSWindow *whole;
static NSMenu *guest_menu;
static NSMenuItem *vm_item; /* our own menu beside those of the guest's app */
static void set_whole(bool on), windows_again(void);
static NSMenuItem *switch_entry(void), *menu_named(NSString *title);
static NSMenu *menu_of_whole(void), *menu_now(void);
static void take_bar(NSString *line);
static void show_switch(void);

@implementation GuestMenus
- (void)menuWillOpen:(NSMenu *)m { if (m.supermenu == NSApp.mainMenu) say(@"menus\n"); }
- (void)choose:(NSMenuItem *)i { say([NSString stringWithFormat:@"choose %@\n", i.representedObject]); }
- (void)raise:(NSMenuItem *)i {
    [NSApp activateIgnoringOtherApps:YES];
    if (windows[i.representedObject].isMiniaturized) [windows[i.representedObject] deminiaturize:nil];
    else say([NSString stringWithFormat:@"raise %@\n", i.representedObject]);
}
- (void)shareClipboard:(NSMenuItem *)i {
    [clip_settings() setBool:i.state == NSControlStateValueOn forKey:@"clipboardOff"];
    i.state = clip_on() ? NSControlStateValueOn : NSControlStateValueOff;
    clip_told = -2;
    clip_offer();
}
- (void)switchView:(NSMenuItem *)i {
    set_whole(!whole_on);
}
- (void)dock:(NSMenuItem *)i {
    [NSApp activateIgnoringOtherApps:YES];
    say([NSString stringWithFormat:@"dockdo %@\n", i.representedObject]);
}
@end

static NSString *coded(NSString *s) { return [s stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet] ?: @""; }

/* Fills M with the guest's entries, in place if they are the same ones, since the menu may be open. PLACE is where M is in the guest's menu bar. */
static void fill_menu(NSMenu *m, NSArray<NSDictionary *> *entries, NSString *place) {
    NSMutableArray<NSNumber *> *shown = [NSMutableArray array];
    for (NSUInteger n = 0; n < entries.count; n++) {
        bool line = !entries[n][@"t"], after_line = !shown.count || !entries[shown.lastObject.unsignedIntegerValue][@"t"];
        if (m == guest_menu ? n > 0 && !line : !line || !after_line) [shown addObject:@(n)]; /* the first menu of the bar is Apple's */
    }
    if (shown.count && !entries[shown.lastObject.unsignedIntegerValue][@"t"]) [shown removeObjectAtIndex:shown.count - 1];
    bool same = (NSUInteger)m.numberOfItems - (m == guest_menu && vm_item.menu == m) == shown.count;
    for (NSUInteger i = 0; same && i < shown.count; i++) same = [m itemAtIndex:(NSInteger)i].isSeparatorItem ? !entries[shown[i].unsignedIntegerValue][@"t"]
                                                                                                              : [[m itemAtIndex:(NSInteger)i].title isEqual:entries[shown[i].unsignedIntegerValue][@"t"] ?: @""];
    if (!same) [m removeAllItems];
    static NSDictionary *local;
    if (!local) local = @{@"hide:": @"hide:", @"hideOtherApplications:": @"hideOtherApplications:", @"unhideAllApplications:": @"unhideAllApplications:"};
    for (NSUInteger i = 0; i < shown.count; i++) {
        NSDictionary *e = entries[shown[i].unsignedIntegerValue];
        if (!same) [m addItem:e[@"t"] ? [[NSMenuItem alloc] initWithTitle:e[@"t"] action:NULL keyEquivalent:@""] : [NSMenuItem separatorItem]];
        NSMenuItem *item = [m itemAtIndex:(NSInteger)i];
        if (!e[@"t"]) continue;
        NSString *here = place.length ? [NSString stringWithFormat:@"%@ %@", place, shown[i]] : shown[i].stringValue, *act = e[@"i"] ? local[e[@"i"]] : nil;
        item.enabled = !e[@"d"];
        item.state = !e[@"s"] ? NSControlStateValueOff : [e[@"s"] isEqual:@"✓"] ? NSControlStateValueOn : NSControlStateValueMixed;
        unsigned short drawn = shortcut_key([e[@"g"] intValue]);
        item.keyEquivalent = drawn ? [NSString stringWithCharacters:&drawn length:1] : [e[@"k"] lowercaseString] ?: @"";
        item.keyEquivalentModifierMask = shortcut_modifiers([e[@"m"] intValue]);
        item.alternate = e[@"a"] != nil;
        if (e[@"c"]) {
            if (!item.submenu) {
                item.submenu = [[NSMenu alloc] initWithTitle:e[@"t"]];
                item.submenu.autoenablesItems = NO;
                item.submenu.delegate = menus;
            }
            fill_menu(item.submenu, e[@"c"], here);
        } else {
            item.submenu = nil;
            item.representedObject = [NSString stringWithFormat:@"%@ %@", coded(e[@"t"]), here];
            item.target = act ? NSApp : menus;
            item.action = act ? NSSelectorFromString(act) : @selector(choose:);
            if (act) [local_entries addObject:item];
        }
    }
}

static void forget_closed(void);

static void take_menus(NSString *line) {
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![d isKindOfClass:NSDictionary.class]) return;
    away = d[@"away"];
    own_entries = d[@"dock"];
    forget_closed();
    local_entries = [NSMutableArray array];
    if (!guest_menu) {
        printf("the program's menu bar has %lu menus\n", (unsigned long)[d[@"bar"] count]);
        guest_menu = [[NSMenu alloc] initWithTitle:@""];
        guest_menu.autoenablesItems = NO;
        vm_item = menu_named(@"VM");
        fill_vm_item();
        NSApp.mainMenu = menu_now();
    }
    fill_menu(guest_menu, d[@"bar"], @"");
    if (vm_item.menu != guest_menu) [guest_menu addItem:vm_item];
}


/* FULL: on the way into a full screen of its own, in it, or on the way out. */
@interface GuestWindow : NSWindow <NSWindowDelegate>
@property bool full;
@end

@interface GuestView : NSView
@property int number, pid; /* the guest's */
@property bool presented;
@property int asleep; /* in the Dock: 1 once the guest has said so, 2 once it's also gone from the guest's list */
@property CGRect guest; /* in points of the guest's screen, from its top left corner */
@property double opened, pictured; /* when it opened, when it last had a picture that isn't black */
@property (nonatomic, strong) CALayer *front, *spinner; /* the guest's picture, over the empty window's own color; what shows until there is one */
@property (nonatomic, strong) NSData *fronts; /* the boxes of the windows in front of it that cover a part, in the guest's points */
@property double moved; /* when those or its own place last changed */
@property bool filled; /* it has had the size of its full screen, so another size is the guest's own wish */
@end

/* The Mac's own look for something that takes a moment. */
static CALayer *new_spinner(void) {
    CALayer *c = [CALayer layer], *bar = [CALayer layer];
    CAReplicatorLayer *ring = [CAReplicatorLayer layer];
    [NSApp.effectiveAppearance performAsCurrentDrawingAppearance:^{
        bar.backgroundColor = NSColor.secondaryLabelColor.CGColor;
    }];
    c.hidden = YES;
    ring.bounds = CGRectMake(0, 0, 32, 32);
    ring.instanceCount = 8;
    ring.instanceDelay = 0.1;
    ring.instanceTransform = CATransform3DMakeRotation(-M_PI / 4, 0, 0, 1);
    bar.frame = CGRectMake(14.25, 21.5, 3.5, 9);
    bar.cornerRadius = 1.75;
    bar.opacity = 0.2f;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @1;
    fade.toValue = @0.2;
    fade.duration = 0.8;
    fade.repeatCount = HUGE_VALF;
    [bar addAnimation:fade forKey:@"fade"];
    [ring addSublayer:bar];
    [c addSublayer:ring];
    return c;
}

static void place_spinner(CALayer *c, CGRect r) {
    if (CGRectEqualToRect(c.frame, r)) return;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    c.frame = r;
    c.sublayers.firstObject.position = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    [CATransaction commit];
}

/* 64 points of the window, and 32 along its title bar with the buttons, are enough to tell. A new window can have a few points of color before the rest is drawn, so it counts as
 * black until a quarter of it or most of its title bar isn't. */
static bool black(CGRect r, bool fresh) {
    size_t w = IOSurfaceGetWidth(screen), h = IOSurfaceGetHeight(screen), row = IOSurfaceGetBytesPerRow(screen);
    double k = w / points.width;
    int inside = 0, title = 0;
    IOSurfaceLock(screen, kIOSurfaceLockReadOnly, NULL);
    const uint8_t *at = IOSurfaceGetBaseAddress(screen);
    for (int i = 0; i < 96; i++) {
        double x = (r.origin.x + r.size.width * (i % 8 + 0.5) / 8) * k, y = (r.origin.y + r.size.height * (i / 8 + 0.5) / 8) * k;
        if (i >= 64) x = (r.origin.x + (i - 64) * 3) * k, y = (r.origin.y + 15) * k;
        if (x >= 0 && y >= 0 && x < w && y < h) *(i < 64 ? &inside : &title) += (*(const uint32_t *)(at + (size_t)y * row + (size_t)x * 4) & 0xffffff) != 0;
    }
    IOSurfaceUnlock(screen, kIOSurfaceLockReadOnly, NULL);
    return fresh ? inside < 16 && title < 20 : !inside && !title;
}

/* The guest draws all windows on one screen, so the picture of a covered window would hold parts of the others. Such a window gets a picture of its own: what shows
 * is copied from the screen, and what is covered stays as it was last seen. For that each window is also copied now and then while nothing covers it. */
@implementation GuestView {
    uint32_t *own, *newest;
    size_t across, tall;
    double copied;
    bool later;
    IOSurfaceRef shown[2];
    int turn;
    bool frozen, drawn;
    uint32_t *pane; /* the guest's own picture of the whole window, once it was covered */
    size_t pane_x, pane_y;
    double first, rounded, empty; /* when its first picture came; when its corners were last looked at; since when the guest draws it black */
}
- (void)dealloc {
    free(own);
    free(newest);
    free(pane);
    for (int i = 0; i < 2; i++) if (shown[i]) CFRelease(shown[i]);
}

/* A strip of that picture. The guest sends all of them when the size changes, and later those with something new. */
- (void)strip:(NSData *)packed of:(size_t)x by:(size_t)y at:(size_t)from rows:(size_t)rows last:(bool)last {
    if (!x || !y || x > 16384 || y > 16384 || from > y || rows > y - from) return;
    if (x != pane_x || y != pane_y) free(pane), pane = calloc(x * y, 4), pane_x = x, pane_y = y;
    if (!pane) return (void)(pane_x = pane_y = 0);
    if (rows && compression_decode_buffer((uint8_t *)(pane + from * x), rows * x * 4, packed.bytes, packed.length, NULL, COMPRESSION_LZ4) != rows * x * 4) return;
    size_t wide = MIN(x, across), high = MIN(y, tall);
    if (!last || !_fronts.length || !own || MAX(x, across) - wide > 2 || MAX(y, tall) - high > 2) return;
    for (size_t j = 0; j < high; j++) for (size_t i = 0; i < wide; i++) own[j * across + i] = pane[j * x + i] | 0xff000000;
    [self show];
}

- (box)box:(CGRect)r by:(double)k { return (box){(int)lround(r.origin.x * k), (int)lround(r.origin.y * k), (int)lround(CGRectGetMaxX(r) * k), (int)lround(CGRectGetMaxY(r) * k)}; }

- (void)copy:(const box *)b count:(int)n of:(box)w to:(uint32_t *)to {
    if (IOSurfaceLock(screen, kIOSurfaceLockReadOnly, NULL)) return;
    for (int i = 0; i < n; i++)
        copy_box(IOSurfaceGetBaseAddress(screen), IOSurfaceGetBytesPerRow(screen), (int)IOSurfaceGetWidth(screen), (int)IOSurfaceGetHeight(screen), w, b[i], to);
    IOSurfaceUnlock(screen, kIOSurfaceLockReadOnly, NULL);
}

/* The window's own picture if something covers it, else NULL. */
- (IOSurfaceRef)alone {
    double k = (double)IOSurfaceGetWidth(screen) / points.width, now = CFAbsoluteTimeGetCurrent();
    box w = [self box:_guest by:k];
    size_t x = (size_t)(w.x1 - w.x0), y = (size_t)(w.y1 - w.y0);
    if (x != across || y != tall) {
        uint32_t *old = own;
        size_t old_x = across, old_y = tall;
        free(newest);
        own = calloc(x * y, 4), newest = calloc(x * y, 4);
        for (int i = 0; i < 2; i++) if (shown[i]) CFRelease(shown[i]), shown[i] = NULL;
        across = x, tall = y, copied = 0;
        if (!own || !newest) return free(old), across = 0, NULL;
        /* The guest's screen changes its size while a window with a full screen covers this one. Then the old picture stays, at the new size. */
        if (old && old_x && old_y && _fronts.length) stretch(old, old_x, old_y, own, x, y);
        else [self copy:&w count:1 of:w to:own];
        free(old);
    }
    int n = (int)(_fronts.length / sizeof(CGRect));
    if (!n) {
        /* The list of windows can come after the picture, so a copy counts only once some time has passed without news of a cover. */
        if (now - copied >= 0.25 && now - _moved > 0.15) {
            if (copied) { uint32_t *t = own; own = newest, newest = t; }
            [self copy:&w count:1 of:w to:newest];
            copied = now;
        } else if (!later) {
            later = true;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300000000), dispatch_get_main_queue(), ^{ self->later = false; [self show]; });
        }
        return NULL;
    }
    if (copied && _moved - copied > 0.1) { uint32_t *t = own; own = newest, newest = t; }
    copied = 0;
    box front[32], left[256];
    /* While windows move, the picture and the list don't fit together to the point. */
    bool moving = now - _moved < 0.15;
    if (n > 32) n = 32;
    for (int i = 0; i < n; i++) front[i] = [self box:CGRectInset(with_shadow(((const CGRect *)_fronts.bytes)[i]), moving ? -12 : 0, moving ? -12 : 0) by:k];
    [self copy:left count:left_of(w, front, n, left, 256) of:w to:own];
    if (moving && !later) {
        later = true;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200000000), dispatch_get_main_queue(), ^{ self->later = false; [self show]; });
    }
    return [self surface:own];
}

/* A copy right away. The card may draw black into the surface that the window shows, which nothing else can stand in for yet. */
- (IOSurfaceRef)at_once {
    box w = [self box:_guest by:(double)IOSurfaceGetWidth(screen) / points.width];
    if (!across) return NULL;
    [self copy:&w count:1 of:w to:newest];
    copied = CFAbsoluteTimeGetCurrent();
    return [self surface:newest];
}

- (IOSurfaceRef)surface:(const uint32_t *)from {
    size_t x = across, y = tall;
    turn = !turn;
    if (!shown[turn]) {
        size_t row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, x * 4);
        shown[turn] = IOSurfaceCreate((__bridge CFDictionaryRef)@{(__bridge id)kIOSurfaceWidth: @(x), (__bridge id)kIOSurfaceHeight: @(y), (__bridge id)kIOSurfaceBytesPerElement: @4,
                                                                  (__bridge id)kIOSurfaceBytesPerRow: @(row), (__bridge id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
    }
    IOSurfaceRef s = shown[turn];
    if (!s || IOSurfaceLock(s, 0, NULL)) return NULL;
    for (size_t i = 0; i < y; i++) memcpy((uint8_t *)IOSurfaceGetBaseAddress(s) + i * IOSurfaceGetBytesPerRow(s), from + i * x, x * 4);
    IOSurfaceUnlock(s, 0, NULL);
    return s;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

/* The guest's windows have round corners of several sizes on a black screen. The first point of the top left one that isn't black, on the way to the middle, tells the size. */
- (void)round {
    if (_fronts.length || self.window.level != NSNormalWindowLevel || self.layer.cornerRadius == 0) return;
    double k = IOSurfaceGetWidth(screen) / points.width;
    size_t x = (size_t)lround(_guest.origin.x * k), y = (size_t)lround(_guest.origin.y * k), i = 0, most = (size_t)(16 * k);
    if (_guest.origin.x < 0 || _guest.origin.y < 0 || x + most >= IOSurfaceGetWidth(screen) || y + most >= IOSurfaceGetHeight(screen)) return;
    IOSurfaceLock(screen, kIOSurfaceLockReadOnly, NULL);
    const uint8_t *at = IOSurfaceGetBaseAddress(screen);
    size_t row = IOSurfaceGetBytesPerRow(screen);
    for (; i < most; i++) {
        const uint8_t *p = at + (y + i) * row + (x + i) * 4;
        if (p[0] + p[1] + p[2] > 60) break;
    }
    IOSurfaceUnlock(screen, kIOSurfaceLockReadOnly, NULL);
    double radius = round(i / k / (1 - M_SQRT1_2));
    if (i == most || radius < 4 || radius == self.layer.cornerRadius) return;
    self.layer.cornerRadius = radius;
    note([NSString stringWithFormat:@"window %d has corners of %.0f", _number, radius]);
    [self.window invalidateShadow];
}

- (void)put:(id)picture at:(CGRect)frame {
    CALayer *whole = _front.sublayers.firstObject;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    whole.frame = frame;
    whole.contents = picture;
    [CATransaction commit];
}

/* The guest's window server draws a window black for a moment while it opens and closes: its title bar and buttons too. The last picture stays then.
 * A window that is black for longer is black itself. */
#define BLACK_ITSELF 5.0

- (void)uncover:(bool)picture {
    [CATransaction begin];
    CATransaction.disableActions = YES;
    _front.hidden = !picture;
    [CATransaction commit];
}

/* The card draws into the same few surfaces in turn, so the last good one turns black as well. This shows the window's own copy instead. */
- (void)freeze {
    if (frozen || !copied || !_pictured) return;
    IOSurfaceRef s = [self surface:newest];
    if (!s) return;
    frozen = true;
    [self put:(__bridge id)s at:CGRectMake(0, 0, across * points.width / IOSurfaceGetWidth(screen), tall * points.width / IOSurfaceGetWidth(screen))];
}

/* The layer holds the whole screen, moved so that the guest's window shows. */
- (void)show {
    if (_spinner) place_spinner(_spinner, self.bounds);
    if (!screen || !points.width || _asleep) return;
    double now = CFAbsoluteTimeGetCurrent();
    if (!black(_guest, !_pictured || now - first < 1)) {
        if (empty && _pictured) note([NSString stringWithFormat:@"window %d is drawn again", _number]);
        empty = 0;
    } else if (!empty) {
        empty = now;
        note([NSString stringWithFormat:@"window %d is black in the guest", _number]);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(BLACK_ITSELF * NSEC_PER_SEC) + 20000000), dispatch_get_main_queue(), ^{ [self show]; });
    }
    if (empty && now - empty < BLACK_ITSELF) return [self freeze];
    if (!_pictured) {
        first = now;
        [_spinner removeFromSuperlayer];
        _spinner = nil;
        if (empty) printf("window %d is still black after %.0f s, that's no picture\n", _number, BLACK_ITSELF);
    }
    if (!drawn && !empty) {
        drawn = true;
        note([NSString stringWithFormat:@"window %d has its first picture", _number]);
        printf("a window's first picture came %.1f s after it opened\n", now - _opened);
        if (self.window.level == NSNormalWindowLevel) {
            int number = _number;
            [CATransaction flush];
            dispatch_async(dispatch_get_main_queue(), ^{ said_at(wall_ms(), true, [NSString stringWithFormat:@"window %d has its first real picture on this Mac", number]); });
        }
    }
    if (!_pictured || now - rounded > 1) rounded = now, [self round];
    _pictured = now;
    frozen = false;
    IOSurfaceRef alone = [self alone];
    if (!alone && now - first < 1) alone = [self at_once];
    CGRect in = self.area;
    double sx = in.size.width / _guest.size.width, sy = in.size.height / _guest.size.height;
    if (!CGRectEqualToRect(_front.frame, in)) {
        [CATransaction begin];
        CATransaction.disableActions = YES;
        _front.frame = in;
        if (!CGRectEqualToRect(in, self.bounds)) self.layer.backgroundColor = NSColor.blackColor.CGColor;
        [CATransaction commit];
    }
    in.origin = CGPointMake(0, 0);
    [self put:(__bridge id)(alone ?: screen) at:alone ? in : CGRectMake(-_guest.origin.x * sx, (CGRectGetMaxY(_guest) - points.height) * sy, points.width * sx, points.height * sy)];
    [self uncover:true];
}

/* Where the guest's window shows: everywhere, but in its real size once it has filled a full screen and then took another size. */
- (CGRect)area {
    CGRect b = self.bounds;
    if (!((GuestWindow *)self.window).full) _filled = false;
    if (fabs(b.size.width - _guest.size.width) < 2 && fabs(b.size.height - _guest.size.height) < 2) return _filled = ((GuestWindow *)self.window).full, b;
    return _filled ? centered(b, _guest.size) : b;
}

- (CGPoint)place { return place_in_guest(NSEvent.mouseLocation, [self.window convertRectToScreen:[self convertRect:self.area toView:nil]], _guest); }

- (void)resetCursorRects { if (pointer) [self addCursorRect:self.bounds cursor:pointer]; }

- (void)mouse:(NSEvent *)e as:(CGEventType)type {
    CGPoint m = self.place;
    pointer_moves++;
    if (pointer && NSApp.isActive) [pointer set];
    say([NSString stringWithFormat:@"mouse %d %ld %ld %.1f %.1f %lu\n", (int)type, (long)e.buttonNumber, type == kCGEventMouseMoved ? 0 : (long)e.clickCount, m.x,
         m.y, (unsigned long)e.modifierFlags]);
}

- (void)mouseDown:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseDown]; }
- (void)mouseUp:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseUp]; }
- (void)mouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventLeftMouseDragged]; }
- (void)mouseMoved:(NSEvent *)e { [self mouse:e as:kCGEventMouseMoved]; }
/* The guest hears that the pointer went away, or what opened under it, such as the green button's menu, stays open and keeps the pointer's look and the arrow keys. */
- (void)mouseExited:(NSEvent *)e {
    (void)e;
    int before = pointer_moves;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80000000), dispatch_get_main_queue(), ^{
        if (before != pointer_moves || !self.window.visible || NSEvent.pressedMouseButtons) return;
        CGPoint m = self.place;
        say([NSString stringWithFormat:@"mouse %d 0 0 %.1f %.1f 0\n", (int)kCGEventMouseMoved, m.x, m.y]);
    });
}
- (void)rightMouseDown:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseDown]; }
- (void)rightMouseUp:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseUp]; }
- (void)rightMouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventRightMouseDragged]; }
- (void)otherMouseDown:(NSEvent *)e { [self mouse:e as:kCGEventOtherMouseDown]; }
- (void)otherMouseUp:(NSEvent *)e { [self mouse:e as:kCGEventOtherMouseUp]; }
- (void)otherMouseDragged:(NSEvent *)e { [self mouse:e as:kCGEventOtherMouseDragged]; }
- (void)scrollWheel:(NSEvent *)e {
    CGPoint m = self.place;
    double k = e.hasPreciseScrollingDeltas ? 1 : 10;
    say([NSString stringWithFormat:@"scroll %.1f %.1f %.1f %.1f %lu %lu\n", m.x, m.y, e.scrollingDeltaX * k, e.scrollingDeltaY * k, (unsigned long)e.phase, (unsigned long)e.momentumPhase]);
}
- (void)key:(NSEvent *)e down:(int)down { say([NSString stringWithFormat:@"key %d %d %lu\n", e.keyCode, down, (unsigned long)e.modifierFlags]); }
- (void)keyDown:(NSEvent *)e { [self key:e down:e.isARepeat ? 2 : 1]; }
- (void)keyUp:(NSEvent *)e { [self key:e down:0]; }
- (void)flagsChanged:(NSEvent *)e {
    for (size_t i = 0; i < MODIFIERS; i++)
        if (modifiers[i].code == e.keyCode) [self key:e down:(e.modifierFlags & modifiers[i].flag) != 0];
}
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if (!self.window.isKeyWindow || e.type != NSEventTypeKeyDown) return NO;
    /* The guest's program looks through its shortcuts itself. Its menus are here too, and an entry such as "move left", with an arrow key, would take that key from the window. */
    if (!(e.modifierFlags & NSEventModifierFlagCommand)) {
        [self key:e down:e.isARepeat ? 2 : 1];
        return YES;
    }
    if (next_window_key(e)) return next_window(e), YES;
    const NSEventModifierFlags all = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl;
    if (!whole_on) for (NSMenuItem *i in local_entries)
        if (i.keyEquivalent.length && [i.keyEquivalent isEqual:e.charactersIgnoringModifiers.lowercaseString] && i.keyEquivalentModifierMask == (e.modifierFlags & all)) return [NSApp sendAction:i.action to:i.target from:i];
    [self key:e down:1];
    [self key:e down:0];
    return YES;
}

- (void)updateTrackingAreas {
    for (NSTrackingArea *a in self.trackingAreas) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
    [super updateTrackingAreas];
}
@end

/* Cmd+` or what the Mac's settings have in its place. In the guest nobody handles it. */
static bool next_window_key(NSEvent *e) {
    static int (*ask)(int, unichar *, unichar *, unsigned *);
    unichar c = 0, code = 0;
    unsigned held = 0;
    const NSEventModifierFlags all = NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl;
    if (!ask) ask = dlsym(RTLD_DEFAULT, "CGSGetSymbolicHotKeyValue");
    if (!ask || ask(27, &c, &code, &held) || !(held & NSEventModifierFlagCommand)) code = 50, held = NSEventModifierFlagCommand;
    return e.keyCode == code && (e.modifierFlags & all) == (held & all);
}

@implementation GuestWindow
- (int)number { return ((GuestView *)self.contentView).number; }
- (void)fill:(NSSize)s { say([NSString stringWithFormat:@"fill %d %.0f %.0f\n", self.number, s.width, s.height]); }
- (void)windowDidEnterFullScreen:(NSNotification *)n {
    note([NSString stringWithFormat:@"window %d has a full screen of %.0f x %.0f", self.number, self.frame.size.width, self.frame.size.height]);
    one_full = true;
    tell_dock();
    fit_screen();
    /* The guest's screen gets its new size a little later. */
    for (int i = 0; i < 4; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i * i * 300000000ll), dispatch_get_main_queue(), ^{ if (one_full && self.full) [self fill:self.frame.size]; });
}
- (void)windowWillExitFullScreen:(NSNotification *)n {
    one_full = false;
    [self fill:NSMakeSize(0, 0)];
    tell_dock();
    fit_screen();
}
- (void)windowDidExitFullScreen:(NSNotification *)n {
    self.full = false;
    self.styleMask = NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable;
    self.collectionBehavior = NSWindowCollectionBehaviorDefault;
    GuestView *v = (GuestView *)self.contentView;
    [self setFrame:here(v.guest) display:NO];
    [self makeFirstResponder:v];
    [v show];
    note([NSString stringWithFormat:@"window %d is back from its full screen", v.number]);
}
- (void)windowDidFailToEnterFullScreen:(NSWindow *)w { [self windowDidExitFullScreen:nil]; }
- (BOOL)canBecomeKeyWindow { return self.level == NSNormalWindowLevel; }
- (BOOL)canBecomeMainWindow { return self.level == NSNormalWindowLevel; }
/* A window picked on the Mac's side, as in Mission Control. A click tells the guest by itself. */
- (void)becomeKeyWindow {
    [super becomeKeyWindow];
    NSUInteger now = NSApp.currentEvent.type;
    if (whole_on || now == NSEventTypeLeftMouseDown || now == NSEventTypeRightMouseDown) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100000000), dispatch_get_main_queue(), ^{
        GuestView *v = (GuestView *)self.contentView;
        if (!self.isKeyWindow || whole_on || v.asleep || front_window == v.number || ![order containsObject:@(v.number)]) return;
        note([NSString stringWithFormat:@"window %d was picked on the Mac", v.number]);
        say([NSString stringWithFormat:@"raise %d\n", v.number]);
    });
}
/* A key held while another program takes over would stay down in the guest. */
- (void)resignKeyWindow {
    [super resignKeyWindow];
    for (size_t i = 0; i < MODIFIERS; i++) say([NSString stringWithFormat:@"key %d 0 0\n", modifiers[i].code]);
}
@end

static void give_layers(GuestView *v, bool filled) {
    v.layer = [CALayer layer];
    v.wantsLayer = YES;
    v.layer.masksToBounds = YES;
    if (filled) [NSApp.effectiveAppearance performAsCurrentDrawingAppearance:^{ v.layer.backgroundColor = NSColor.windowBackgroundColor.CGColor; }];
    if (filled) [v.layer addSublayer:v.spinner = new_spinner()];
    [v.layer addSublayer:v.front = [CALayer layer]];
    v.front.masksToBounds = YES;
    v.front.backgroundColor = NSColor.blackColor.CGColor;
    v.front.hidden = YES;
    [v.front addSublayer:[CALayer layer]];
}

/* The green button. The Mac gives the window a full screen, and the guest's window takes its size. Pressed there again, it goes back. */
static void turn_full(NSNumber *id) {
    GuestWindow *w = (GuestWindow *)windows[id];
    if (!w || whole_on || w.level != NSNormalWindowLevel) return;
    if (!w.full) {
        w.full = true;
        w.delegate = w;
        w.styleMask |= NSWindowStyleMaskResizable;
        w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
        [w makeKeyAndOrderFront:nil];
    }
    [w toggleFullScreen:nil];
}

/* Menus and tooltips lie above all windows. A dialog or a panel doesn't: it's in front of its program's windows by its place in the guest's list. */
static bool on_top(int layer) { return layer > 100; }

static NSWindow *new_window(CGRect r, int layer) {
    layer = on_top(layer);
    GuestWindow *w = [[GuestWindow alloc] initWithContentRect:here(r) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    GuestView *v = [[GuestView alloc] initWithFrame:NSMakeRect(0, 0, r.size.width, r.size.height)];
    v.opened = CFAbsoluteTimeGetCurrent();
    give_layers(v, !layer);
    if (!layer) v.layer.cornerRadius = 10;
    w.contentView = v;
    [w makeFirstResponder:v];
    w.opaque = NO;
    w.backgroundColor = NSColor.clearColor;
    w.ignoresMouseEvents = NO;
    w.hasShadow = YES;
    w.animationBehavior = layer ? NSWindowAnimationBehaviorNone : NSWindowAnimationBehaviorDocumentWindow;
    w.releasedWhenClosed = NO;
    w.level = layer ? NSPopUpMenuWindowLevel : NSNormalWindowLevel;
    w.hidesOnDeactivate = layer != 0;
    if (layer) w.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
    return w;
}

/* The first window of a program has AppKit load what all later ones use. A window that never shows does that while the VM still starts. */
static void warm_up(void) {
    @autoreleasepool {
        NSWindow *w = new_window(CGRectMake(0, 0, 800, 600), 0);
        [w displayIfNeeded];
        [CATransaction flush];
        [w close];
    }
    said_at(wall_ms(), false, @"its first window was tried out unseen");
}

/* Where the Mac's Dock is on the screen that stands for the guest's, as far as it keeps windows off there. */
static void tell_dock(void) {
    NSRect v = NSScreen.mainScreen.visibleFrame;
    double left = NSMinX(v) - NSMinX(home), right = NSMaxX(home) - NSMaxX(v), below = NSMinY(v) - NSMinY(home), high = home.size.height, across = home.size.width;
    if (!beside_dock.width && !beside_dock.height) beside_dock = CGSizeMake(fmax(left, right), left > 5 || right > 5 ? 0 : below);
    CGRect r = whole_on || one_full ? CGRectMake(0, 0, 0, 0) : left > 5 ? CGRectMake(0, 0, left, high) : right > 5 ? CGRectMake(across - right, 0, right, high) : CGRectMake(0, high - below, across, below);
    say([NSString stringWithFormat:@"dock %.0f %.0f %.0f %.0f %d\n", r.origin.x, r.origin.y, r.size.width, r.size.height, left > 5 ? 3 : right > 5 ? 4 : 2]);
}

static NSNumber *behind(NSEvent *e) {
    int pid = order.count ? ((GuestView *)windows[order[0]].contentView).pid : 0;
    NSMutableArray<NSNumber *> *own = [NSMutableArray array];
    for (NSNumber *n in order) if (((GuestView *)windows[n].contentView).pid == pid) [own addObject:n];
    return own.count < 2 ? nil : e.modifierFlags & NSEventModifierFlagShift ? own[1] : own.lastObject;
}
static void next_window(NSEvent *e) {
    NSNumber *n = behind(e);
    if (n) say([NSString stringWithFormat:@"raise %@\n", n]);
}

/* Puts the windows into the guest's order. A click goes to whatever the guest has at that place, so both sides need the same one. */
static void arrange(void) {
    NSWindow *above = nil;
    if (whole_on) return;
    for (NSNumber *id in order) {
        NSWindow *w = windows[id];
        if (!((GuestView *)w.contentView).presented) continue;
        if (w.isMiniaturized) continue;
        if (above) [w orderWindow:NSWindowBelow relativeTo:above.windowNumber];
        else if (NSApp.isActive && id.intValue == front_window) [w makeKeyAndOrderFront:nil];
        above = w;
    }
}

/* A new window comes up at once, empty in the Mac's own color until its picture comes, and with a spinner if that takes longer than one notices. A menu waits for its picture for half a second. */
static bool presented_any;
/* An app without a Dock icon has none here either. */
static bool no_place(void) { return !mine && own_app < 0; }
static void present(GuestView *v) {
    NSWindow *w = v.window;
    if (whole_on || v.presented || !w || ![windows.allValues containsObject:w]) return;
    v.presented = true;
    if (!presented_any && !no_place()) presented_any = true, NSApp.activationPolicy = NSApplicationActivationPolicyRegular, [NSApp activateIgnoringOtherApps:YES], wear_icon();
    if (!mine) show_switch();
    [w orderFrontRegardless];
    if (w.level != NSNormalWindowLevel) return;
    said_at(wall_ms(), false, [NSString stringWithFormat:@"window %d shows on this Mac, still empty", v.number]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250000000), dispatch_get_main_queue(), ^{ place_spinner(v.spinner, v.bounds); if (!v.spinner) return; v.spinner.hidden = NO; note([NSString stringWithFormat:@"window %d shows the spinner", v.number]); });
    [w makeKeyWindow];
    arrange();
}

/* A window that goes into the guest's Dock goes into the Mac's. It keeps its last picture, since the guest no longer draws it. */
static void put_away(NSNumber *id, bool really) {
    NSWindow *w = windows[id];
    GuestView *v = (GuestView *)w.contentView;
    if (!w || (really ? v.asleep : v.asleep != 1)) return;
    v.asleep = really;
    if (whole_on) return;
    if (really) [w miniaturize:nil];
    else [w deminiaturize:nil];
}

static void came_back(NSWindow *w) {
    NSNumber *id = [windows allKeysForObject:w].firstObject;
    if (id && ((GuestView *)w.contentView).asleep) say([NSString stringWithFormat:@"raise %@\n", id]);
    if (id && whole_on) [w orderOut:nil];
}

static void forget_closed(void) {
    for (NSNumber *id in windows.allKeys) {
        if (((GuestView *)windows[id].contentView).asleep != 2) continue;
        bool there = false;
        for (NSDictionary *w in away) there |= [w[@"n"] isEqual:id];
        if (there) continue;
        [windows[id] close];
        [windows removeObjectForKey:id];
    }
}

/* Each tab is a window of its own in the guest, and only the one that shows is on the screen. So when one goes and another of the same program comes in its place, within a moment
 * and in either order, the Mac's window stays and shows the other one from then on. */
#define TOGETHER 0.15
static NSMutableDictionary<NSNumber *, NSWindow *> *leaving;

static bool in_place_of(NSWindow *old, int pid, CGRect r) {
    GuestView *v = (GuestView *)old.contentView;
    CGRect both = CGRectIntersection(v.guest, r);
    return v.pid == pid && !v.asleep && v.presented && old.level == NSNormalWindowLevel && both.size.width > 0.7 * fmax(v.guest.size.width, r.size.width) &&
           both.size.height > 0.7 * fmax(v.guest.size.height, r.size.height);
}

static void hand_over(NSWindow *w, NSNumber *to) {
    GuestView *v = (GuestView *)w.contentView;
    note([NSString stringWithFormat:@"window %d goes on as %@", v.number, to]);
    bool full = ((GuestWindow *)w).full;
    if (full) say([NSString stringWithFormat:@"heir %@ %d\n", to, v.number]);
    v.number = to.intValue;
    if (full && one_full) [(GuestWindow *)w fill:w.frame.size];
    v.moved = CFAbsoluteTimeGetCurrent();
    windows[to] = w;
}

static NSWindow *window_left_by_another(NSNumber *new, int pid, CGRect r, NSMutableSet<NSNumber *> *there) {
    for (NSMutableDictionary<NSNumber *, NSWindow *> *all in leaving ? @[leaving, windows] : @[windows])
        for (NSNumber *id in all.allKeys) {
            NSWindow *w = all[id];
            if ([there containsObject:id] || !in_place_of(w, pid, r)) continue;
            [all removeObjectForKey:id];
            hand_over(w, new);
            return w;
        }
    return nil;
}

static void window_gone(NSNumber *id) {
    NSWindow *w = windows[id];
    GuestView *v = (GuestView *)w.contentView;
    double now = CFAbsoluteTimeGetCurrent();
    for (NSNumber *other in windows.allKeys) {
        GuestView *n = (GuestView *)windows[other].contentView;
        if (n == v || n.presented || now - n.opened > 2 * TOGETHER || !in_place_of(w, n.pid, n.guest)) continue;
        NSWindow *spare = windows[other];
        [windows removeObjectForKey:id];
        v.guest = n.guest;
        w.title = spare.title;
        hand_over(w, other);
        [spare close];
        return [v show];
    }
    [windows removeObjectForKey:id];
    if (!v.presented || w.level != NSNormalWindowLevel) return [w close];
    leaving = leaving ?: [NSMutableDictionary dictionary];
    leaving[id] = w;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TOGETHER * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (leaving[id] != w) return;
        note([NSString stringWithFormat:@"window %@ is gone", id]);
        [leaving removeObjectForKey:id];
        [w close];
    });
}

static NSMutableDictionary<NSNumber *, Beside *> *besides;
static NSArray<NSString *> *last_list;
static void tell_all(NSString *line), follow_front(pid_t app);
static bool shown_elsewhere(pid_t app);

static void take_list(NSArray<NSString *> *lines, CGSize size) {
    NSMutableArray<NSNumber *> *normal = [NSMutableArray array]; /* front to back */
    points = size;
    if (!mine) last_list = lines, tell_all([NSString stringWithFormat:@"windows %lu %.0f %.0f\n%@%s", (unsigned long)lines.count, size.width, size.height, [lines componentsJoinedByString:@"\n"], lines.count ? "\n" : ""]);
    int front_was = front_window;
    front_window = 0;
    for (NSString *l in lines) {
        int id, pid, layer;
        if (sscanf(l.UTF8String, "%d %d %d ", &id, &pid, &layer) != 3 || on_top(layer)) continue;
        front_window = id;
        if (!mine) follow_front(pid);
        break;
    }
    NSMutableSet *left = [NSMutableSet setWithArray:windows.allKeys], *there = [NSMutableSet set];
    for (NSString *l in lines) [there addObject:@(l.intValue)];
    for (NSString *l in lines.reverseObjectEnumerator) {
        int id, pid, layer, used = 0;
        double x, y, w, h;
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf %n", &id, &pid, &layer, &x, &y, &w, &h, &used) < 7 || w < 2 || h < 2 || (mine ? pid != mine : shown_elsewhere(pid))) continue;
        CGRect r = CGRectMake(x, y, w, h);
        NSWindow *win = windows[@(id)];
        [left removeObject:@(id)];
        if (!on_top(layer)) [normal insertObject:@(id) atIndex:0];
        if (!win && !on_top(layer)) win = window_left_by_another(@(id), pid, r, there);
        if (!win) {
            bool beside = false;
            for (NSWindow *other in windows.allValues) beside |= in_place_of(other, pid, r);
            win = windows[@(id)] = new_window(r, layer);
            GuestView *new = (GuestView *)win.contentView;
            new.number = id;
            new.pid = pid;
            new.guest = r;
            note([NSString stringWithFormat:@"window %d is new, layer %d, %.0f x %.0f", id, layer, w, h]);
            if (on_top(layer)) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ present(new); });
            else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, beside ? (int64_t)(TOGETHER * NSEC_PER_SEC) : 0), dispatch_get_main_queue(), ^{ present(new); });
            printf("window %d of the guest, layer %d, %.0f x %.0f at %.0f %.0f\n", id, layer, w, h, x, y);
        }
        if (!((GuestWindow *)win).full && !NSEqualRects(win.frame, here(r))) {
            bool resized = !CGSizeEqualToSize(win.frame.size, r.size);
            if (resized) note([NSString stringWithFormat:@"window %d is now %.0f x %.0f", id, w, h]);
            [win setFrame:here(r) display:NO];
            if (resized) [win invalidateShadow];
            static int lines;
            if (!NSEqualRects(win.frame, here(r)) && lines++ < 5) printf("window %d is at %s and not at %s\n", id, NSStringFromRect(win.frame).UTF8String, NSStringFromRect(here(r)).UTF8String);
        }
        GuestView *v = (GuestView *)win.contentView;
        if (v.asleep == 2) {
            v.asleep = 0;
            if (win.isMiniaturized && !whole_on) [win deminiaturize:nil];
        }
        if (!CGRectEqualToRect(v.guest, r)) v.moved = CFAbsoluteTimeGetCurrent();
        v.guest = r;
        NSMutableData *fronts = [NSMutableData data];
        for (NSString *other in lines) {
            int id2, layer2, pid2;
            CGRect o;
            if (other == l) break;
            if (sscanf(other.UTF8String, "%d %d %d %lf %lf %lf %lf", &id2, &pid2, &layer2, &o.origin.x, &o.origin.y, &o.size.width, &o.size.height) == 7 && CGRectIntersectsRect(with_shadow(o), r))
                [fronts appendBytes:&o length:sizeof o];
        }
        if (![fronts isEqual:v.fronts ?: [NSData data]]) v.moved = CFAbsoluteTimeGetCurrent();
        v.fronts = fronts;
        win.title = @(l.UTF8String + used).stringByRemovingPercentEncoding ?: @"";
        [v show];
    }
    for (NSNumber *id in left) {
        GuestView *v = (GuestView *)windows[id].contentView;
        if (!v) continue;
        if (v.asleep) v.asleep = 2;
        else window_gone(id);
    }
    if ([normal isEqual:order] && front_was == front_window) return;
    order = normal;
    arrange();
}

/* "icon NAME DATA": the program's name and its .icns file, from its own folder in the guest. */
/* The Dock forgets the icon when this program changes how it's listed, by its name or by getting a place in the Dock, and hears of those changes a little later. */
static NSImage *icon;
static NSString *app_name;
static bool no_app; /* every program of the guest has ended */
static void wear_icon(void) {
    bool ours = whole_on || no_app;
    NSImage *now = ours ? nil : icon;
    NSString *name = ours ? @"macOS VM" : app_name;
    note([NSString stringWithFormat:@"icon: %s, in the Dock: %s", ours ? "ours" : icon ? "the app's" : "none", NSApp.activationPolicy == NSApplicationActivationPolicyRegular ? "yes" : "no"]);
    /* A program without a bundle gets its name in the Dock only this way. Not in the headers. */
    CFTypeRef (*me)(void) = dlsym(RTLD_DEFAULT, "_LSGetCurrentApplicationASN");
    int (*set)(int, CFTypeRef, CFStringRef, CFStringRef, CFDictionaryRef *) = dlsym(RTLD_DEFAULT, "_LSSetApplicationInformationItem");
    CFStringRef *key = dlsym(RTLD_DEFAULT, "_kLSDisplayNameKey");
    static NSString *given;
    given = given ?: NSBundle.mainBundle.infoDictionary[@"CFBundleName"];
    if (me && set && key && name.length && ![name isEqual:given]) {
        bool listed = given && NSApp.activationPolicy == NSApplicationActivationPolicyRegular, active = NSApp.isActive;
        given = name;
        /* The Dock keeps the name that a program had when it got its place there, so it gets a new place. */
        if (listed) NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        int bad = set(-2, me(), *key, (__bridge CFStringRef)name, NULL);
        note([NSString stringWithFormat:@"the name is %@ now: %d", name, bad]);
        if (listed) {
            NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
            if (active) [NSApp activateIgnoringOtherApps:YES];
        }
    }
    if (NSApp.activationPolicy != NSApplicationActivationPolicyRegular) return;
    for (int i = 0; i < 4; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i * i * 300000000ll), dispatch_get_main_queue(), ^{
            if (NSApp.activationPolicy == NSApplicationActivationPolicyRegular && now == (whole_on || no_app ? nil : icon)) NSApp.applicationIconImage = now;
        });
}

/* The shape of a menu, a popover or a dialog, which can't be seen on the screen, since something lies under it. */
static void take_mask(NSString *line) {
    NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
    NSWindow *w = part.count == 3 ? windows[@(part[1].intValue)] : nil;
    NSData *png = w ? [[NSData alloc] initWithBase64EncodedString:part[2] options:0] : nil;
    NSBitmapImageRep *shape = png ? [NSBitmapImageRep imageRepWithData:png] : nil;
    if (!shape.CGImage) return;
    CALayer *mask = [CALayer layer];
    mask.contents = (__bridge id)shape.CGImage;
    mask.frame = w.contentView.bounds;
    mask.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    w.contentView.layer.cornerRadius = 0;
    w.contentView.layer.mask = mask;
    [CATransaction commit];
    [w invalidateShadow];
}

/* "pane WINDOW WIDTH HEIGHT ROW ROWS LAST DATA": a part of a covered window's picture. */
static void take_pane(NSString *line) {
    int id, last, used = 0;
    unsigned x, y, from, rows;
    if (sscanf(line.UTF8String, "pane %d %u %u %u %u %d %n", &id, &x, &y, &from, &rows, &last, &used) < 6 || !used) return;
    NSData *d = [[NSData alloc] initWithBase64EncodedString:[line substringFromIndex:(NSUInteger)used] options:0];
    if (d) [(GuestView *)windows[@(id)].contentView strip:d of:x by:y at:from rows:rows last:last];
}

/* A copy of the icon that this program's app folder has. */
static NSString *kept_icon(void) { return [NSBundle.mainBundle.bundlePath.stringByDeletingPathExtension stringByAppendingPathExtension:@"tiff"]; }

/* The app folder gets the icon, so that the Dock has it from the start the next time. */
static void keep_icon(NSImage *i) {
    if (![NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"app"]) return;
    NSData *d = i.TIFFRepresentation;
    if (!d || [d isEqual:[NSData dataWithContentsOfFile:kept_icon()]]) return;
    if ([NSWorkspace.sharedWorkspace setIcon:i forFile:NSBundle.mainBundle.bundlePath options:0]) [d writeToFile:kept_icon() atomically:YES];
}

static void take_icon(NSString *line) {
    NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
    if (part.count < 3) return;
    static int turn;
    int now = ++turn;
    if ([part[1] isEqual:@"-"]) /* The VM may be about to end too, and then its icon would only flash up. */
        return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (now != turn) return;
            icon = nil, app_name = nil, own_entries = nil, no_app = true;
            wear_icon();
            NSApp.mainMenu = menu_now();
        });
    bool back = no_app && guest_menu;
    no_app = false;
    if (back) NSApp.mainMenu = menu_now();
    NSString *name = part[1].stringByRemovingPercentEncoding;
    NSImage *i = [[NSImage alloc] initWithData:[[NSData alloc] initWithBase64EncodedString:part[2] options:0] ?: [NSData data]];
    said_at(wall_ms(), false, [NSString stringWithFormat:@"the VM tells of the app %@", name]);
    printf("the program is %s, %s\n", name.UTF8String, i ? "its icon came too" : "without an icon");
    if (name.length) app_name = name;
    icon = i;
    wear_icon();
    if (i && [name isEqual:NSBundle.mainBundle.infoDictionary[@"CFBundleName"]]) keep_icon(i);
}

static void use_pointer(NSImage *i, NSPoint hot) {
    note([NSString stringWithFormat:@"the pointer is %.0f x %.0f, hot spot %.0f %.0f", i.size.width, i.size.height, hot.x, hot.y]);
    pointer = [[NSCursor alloc] initWithImage:i hotSpot:hot];
    if (NSApp.isActive && [NSApp windowWithWindowNumber:[NSWindow windowNumberAtPoint:NSEvent.mouseLocation belowWindowWithWindowNumber:0]]) [pointer set];
    for (NSWindow *w in windows.allValues) [w invalidateCursorRectsForView:w.contentView];
}

/* "pointer WIDTH HEIGHT X Y DATA": the guest's pointer, which the guest itself doesn't draw. */
static void take_pointer(NSString *line) {
    NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
    if (part.count < 6) return;
    NSImage *i = [[NSImage alloc] initWithData:[[NSData alloc] initWithBase64EncodedString:part[5] options:0] ?: [NSData data]];
    if (!i) return;
    i.size = NSMakeSize(part[1].doubleValue, part[2].doubleValue);
    if (!pointer_told) pointer_told = true, printf("the Mac's pointer takes the guest's look: %s x %s, hot spot %s %s\n", part[1].UTF8String, part[2].UTF8String, part[3].UTF8String, part[4].UTF8String);
    use_pointer(i, NSMakePoint(part[3].doubleValue, part[4].doubleValue));
}

static bool nobody_looks; /* windows can't be opened here */
static bool is_for_another(NSString *line, pid_t owner, bool shown);
static void from_first(NSString *line);

/* A line from the guest that isn't part of the list of windows. On the main thread. */
static void take_line(NSString *line, pid_t owner, bool shown) {
    if (is_for_another(line, owner, shown)) return;
    if ([line hasPrefix:@"icon "]) take_icon(line);
    else if ([line hasPrefix:@"clip "]) clip_from_guest(line);
    else if ([line hasPrefix:@"bar "]) take_bar([line substringFromIndex:4]);
    else if ([line hasPrefix:@"full "]) turn_full(@([line substringFromIndex:5].intValue));
    else if ([line hasPrefix:@"mask "]) take_mask(line);
    else if ([line hasPrefix:@"pane "]) take_pane(line);
    else if ([line hasPrefix:@"pointer "]) take_pointer(line);
    else if ([line hasPrefix:@"menus "]) take_menus([line substringFromIndex:6]);
    else if ([line hasPrefix:@"mac "]) from_first(line);
    else put_away(@([line substringFromIndex:5].intValue), [line hasPrefix:@"away"]);
}

/* Takes what is complete out of TEXT. */
static void take_text(NSMutableString *text) {
    static const char *const single[] = {"icon ", "menus ", "pointer ", "mask ", "bar ", "clip ", "full ", "away ", "back ", "mac ", "of ", "pane "};
    static pid_t owner;
    static bool shown;
    double w, h;
    for (int count = 0, used = 0;;) {
        bool one = false;
        for (int i = 0; i < 12; i++) one |= [text hasPrefix:@(single[i])];
        if (one) {
            NSRange end = [text rangeOfString:@"\n"];
            if (!end.length) return;
            NSString *line = [text substringToIndex:end.location];
            [text setString:[text substringFromIndex:end.location + 1]];
            /* "of APP SHOWN": whom the next line is about. */
            if ([line hasPrefix:@"of "]) {
                int app = 0, icon = 0;
                sscanf(line.UTF8String, "of %d %d", &app, &icon);
                owner = app, shown = icon;
                continue;
            }
            pid_t whose = owner;
            bool has_icon = shown;
            owner = 0;
            dispatch_async(dispatch_get_main_queue(), ^{ take_line(line, whose, has_icon); });
            continue;
        }
        if (sscanf(text.UTF8String, "windows %d %lf %lf\n%n", &count, &w, &h, &used) != 3 || !used) return;
        NSArray *lines = [text componentsSeparatedByString:@"\n"];
        if ((int)lines.count < count + 2) return;
        NSArray *list = [lines subarrayWithRange:NSMakeRange(1, (NSUInteger)count)];
        dispatch_async(dispatch_get_main_queue(), ^{ take_list(list, CGSizeMake(w, h)); });
        [text setString:[[lines subarrayWithRange:NSMakeRange((NSUInteger)count + 1, lines.count - (NSUInteger)count - 1)] componentsJoinedByString:@"\n"]];
        used = 0;
    }
}

static void *talk(void *arg) {
    char **a = arg, kind;
    quick_thread();
    static char data[1 << 20];
    NSString *json = [NSString stringWithFormat:@"{\"op\":\"exec\",\"argv\":[\"%@\"]}", [[@(a[1]) componentsSeparatedByString:@" "] componentsJoinedByString:@"\",\""]];
    NSMutableString *text = [NSMutableString string];
    useconds_t rest = 10000;
    for (int n;;) {
        int fd;
        const CFAbsoluteTime begun = CFAbsoluteTimeGetCurrent();
        while ((fd = ask_open(a[0], 3, 7070, json.UTF8String)) < 0) usleep(10000);
        dispatch_sync(sender, ^{ channel = fd; });
        dispatch_async(dispatch_get_main_queue(), ^{ tell_dock(); });
        while ((n = ask_next(fd, &kind, data, sizeof data)) >= 0) {
            @autoreleasepool {
                if (kind == ASK_EXIT) break;
                if (kind != ASK_STDOUT) {
                    printf("uvm-window: %s\n", data);
                    continue;
                }
                [text appendString:@(data) ?: @""];
                take_text(text);
            }
        }
        printf("uvm-window went away%s\n", n < 0 ? ", or said more at once than fits" : "");
        dispatch_sync(sender, ^{ channel = -1; });
        close(fd);
        [text setString:@""];
        /* A program that can't start, or ends at once, would otherwise be asked for eighty times a second. */
        rest = CFAbsoluteTimeGetCurrent() - begun > 2 ? 10000 : MIN(rest * 2, 5000000);
        usleep(rest);
    }
    return NULL;
}

static void frame_to_all(void);
/* Only the newest frame matters, so a busy main thread gets one block and not one for each. */
void windows_frame(void *surface) {
    static _Atomic(void *) next;
    static atomic_flag begun = ATOMIC_FLAG_INIT;
    if (!mine && !atomic_flag_test_and_set(&begun)) {
        double at = wall_ms();
        dispatch_async(dispatch_get_main_queue(), ^{ said_at(at, false, @"the VM's screen sends its first picture"); });
    }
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
            frame_to_all();
            if (whole_on) [(GuestView *)whole.contentView show];
            else for (NSWindow *w in windows.allValues) [(GuestView *)w.contentView show];
        }
    });
}

void windows_pointer(void *image, int hot_x, int hot_y) {
    if (nobody_looks) return;
    CGImageRef i = image ? CGImageRetain((CGImageRef)image) : NULL;
    dispatch_async(dispatch_get_main_queue(), ^{
        double dots = NSScreen.mainScreen.backingScaleFactor > 1 ? 2 : 1;
        NSImage *n = i ? [[NSImage alloc] initWithCGImage:i size:NSMakeSize(CGImageGetWidth(i) / dots, CGImageGetHeight(i) / dots)] : [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
        CGImageRelease(i);
        if (!pointer_told) use_pointer(n, i ? NSMakePoint(hot_x / dots, hot_y / dots) : NSMakePoint(0, 0));
    });
}

/* The Dock shows an entry with modifiers in place of the one before while they are held: 1 Shift, 2 Option, 4 Control, and Command unless there's 8, as in Carbon. */
static void add_own(NSMenu *m, NSArray<NSDictionary *> *entries) {
    for (NSDictionary *e in entries) {
        if (!e[@"t"]) {
            [m addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSMenuItem *i = [m addItemWithTitle:e[@"t"] action:e[@"n"] ? @selector(dock:) : NULL keyEquivalent:@""];
        int held = [e[@"m"] intValue];
        i.target = menus;
        i.representedObject = e[@"n"];
        i.enabled = !e[@"d"];
        i.state = [e[@"s"] intValue] ? NSControlStateValueOn : NSControlStateValueOff;
        i.keyEquivalentModifierMask = (held & 1 ? NSEventModifierFlagShift : 0) | (held & 2 ? NSEventModifierFlagOption : 0) | (held & 4 ? NSEventModifierFlagControl : 0) |
                                      (held & 8 || !held ? 0 : NSEventModifierFlagCommand);
        i.alternate = held && held != 8;
        if (![e[@"c"] count]) continue;
        i.submenu = [[NSMenu alloc] initWithTitle:e[@"t"]];
        i.submenu.autoenablesItems = NO;
        add_own(i.submenu, e[@"c"]);
    }
}

#include "whole.h"

/* The Dock's wishes go to the guest's app, which does with them what it does on any Mac. A second Quit after 3 s ends the VM as TERM does. */
@interface Quit : NSObject <NSApplicationDelegate>
@end
@implementation Quit
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)a {
    static double asked;
    double now = CFAbsoluteTimeGetCurrent();
    if (mine && !(first_of_all && asked && now - asked > 3)) return say(@"quit\n"), asked = asked ?: now, NSTerminateCancel;
    if (mine) return say(@"mac kill\n"), NSTerminateCancel;
    if (channel < 0 || (asked && now - asked > 3)) kill(getpid(), SIGTERM);
    else say(@"quit\n");
    if (!asked) asked = now;
    return NSTerminateCancel;
}
- (void)applicationDidChangeScreenParameters:(NSNotification *)n { tell_dock(); }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)a hasVisibleWindows:(BOOL)any {
    for (NSWindow *w in windows.allValues) if (w.isMiniaturized) return YES;
    if (!any) say(@"reopen\n");
    return YES;
}
/* The windows as the Dock lists them for an app of the Mac: the front one has a mark. */
- (NSMenu *)applicationDockMenu:(NSApplication *)a {
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    m.autoenablesItems = NO;
    void (^add)(NSString *, NSNumber *, bool) = ^(NSString *title, NSNumber *number, bool front) {
        NSMenuItem *i = [m addItemWithTitle:title action:@selector(raise:) keyEquivalent:@""];
        i.target = menus;
        i.representedObject = number;
        i.state = front ? NSControlStateValueOn : NSControlStateValueOff;
    };
    if (whole_on || no_app) {
        [m addItem:switch_entry()];
        return m;
    }
    for (NSNumber *n in order) if (windows[n].title.length) add(windows[n].title, n, n == order[0]);
    for (NSDictionary *w in away) if (![order containsObject:w[@"n"]]) add(w[@"t"], w[@"n"], false);
    if (m.numberOfItems && own_entries.count) [m addItem:NSMenuItem.separatorItem];
    add_own(m, own_entries);
    [m addItem:NSMenuItem.separatorItem];
    [m addItem:switch_entry()];
    say(@"menus\n");
    return m;
}
@end

/* What a view's layers show, 1200 points wide at most. */
static NSData *shown_by(GuestView *v) {
    CGSize size = v.bounds.size;
    double k = MIN(2, 1200 / size.width);
    size_t w = (size_t)(size.width * k), h = (size_t)(size.height * k);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    NSData *png = nil;
    if (c) {
        CGContextScaleCTM(c, k, k);
        if (v.layer.backgroundColor) CGContextSetFillColorWithColor(c, v.layer.backgroundColor), CGContextFillRect(c, v.bounds);
        CALayer *all = v.front.sublayers.firstObject;
        IOSurfaceRef s = v.front.hidden ? NULL : (__bridge IOSurfaceRef)all.contents;
        if (s && !IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL)) {
            CGContextRef from = CGBitmapContextCreate(IOSurfaceGetBaseAddress(s), IOSurfaceGetWidth(s), IOSurfaceGetHeight(s), 8, IOSurfaceGetBytesPerRow(s), rgb,
                                                      (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
            CGImageRef i = from ? CGBitmapContextCreateImage(from) : NULL;
            if (i) CGContextDrawImage(c, all.frame, i), CGImageRelease(i);
            if (from) CGContextRelease(from);
            IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        }
        CGImageRef i = CGBitmapContextCreateImage(c);
        if (i) png = [[[NSBitmapImageRep alloc] initWithCGImage:i] representationUsingType:NSBitmapImageFileTypePNG properties:@{}], CGImageRelease(i);
        CGContextRelease(c);
    }
    CGColorSpaceRelease(rgb);
    return png;
}

/* Up to a quarter of the pictures, from number FROM on; the text goes to the end of shown.txt. */
static void shown_from(int from, NSString *folder) {
    NSMutableString *t = [NSMutableString stringWithFormat:@"app %d: %s, %s, pointer %.0f x %.0f\n", mine, whole_on ? "whole screen" : "windows", NSApp.isActive ? "active" : "in the background",
                                                           pointer.image.size.width, pointer.image.size.height];
    int n = from;
    for (NSWindow *w in NSApp.orderedWindows) {
        GuestView *v = (GuestView *)w.contentView;
        if (![v isKindOfClass:GuestView.class] || !w.visible || n >= from + SHOWN_MOST / 4 || n >= SHOWN_MOST) continue;
        [shown_by(v) writeToFile:[folder stringByAppendingFormat:@"/shown-%d.png", n] atomically:YES];
        [t appendFormat:@"%d: window %d, %.0f x %.0f, corners %.0f, %s, spinner %s, %s, \"%@\"\n", n++, v.number, v.bounds.size.width, v.bounds.size.height, v.layer.cornerRadius,
                        v.front.hidden ? "empty" : "with its picture", !v.spinner ? "gone" : v.spinner.hidden ? "waits" : "shows", w.isKeyWindow ? "has the keys" : "behind", w.title];
    }
    [t appendString:[events componentsJoinedByString:@"\n"] ?: @""];
    [t appendString:@"\n"];
    int fd = open([folder stringByAppendingString:@"/shown.txt"].fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return;
    (void)!write(fd, t.UTF8String, strlen(t.UTF8String));
    close(fd);
}

static int ask_shown(int from, NSString *folder);

void windows_shown(void (^done)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *here = NSFileManager.defaultManager.currentDirectoryPath;
        unlink("shown.txt");
        shown_from(0, here);
        int others = ask_shown(SHOWN_MOST / 4, here);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, others ? 2 * NSEC_PER_SEC : 0), dispatch_get_main_queue(), done);
    });
}

/* The Dock shows a program's own icon only while it runs, and a plain one for the moment that its entry stays after that. So the entry goes first. */
void windows_end(void) {
    if (pthread_main_np()) return (void)(NSApp.activationPolicy = NSApplicationActivationPolicyAccessory);
    dispatch_async(dispatch_get_main_queue(), ^{ NSApp.activationPolicy = NSApplicationActivationPolicyAccessory; });
    usleep(200000);
}

static void set_up(bool place) {
    static Quit *quit;
    windows = [NSMutableDictionary dictionary];
    menus = [GuestMenus new];
    sender = dispatch_queue_create("uvm.input", DISPATCH_QUEUE_SERIAL);
    home = NSScreen.mainScreen ? NSScreen.mainScreen.frame : NSMakeRect(0, 0, 1440, 900);
    NSApplication *app = NSApplication.sharedApplication;
    if (!place) app.activationPolicy = NSApplicationActivationPolicyAccessory;
    app.delegate = quit = [Quit new];
    /* An app without a window still has its shortcuts, such as Cmd+N. */
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskKeyUp handler:^NSEvent *(NSEvent *e) {
        if (NSApp.keyWindow) return e;
        say([NSString stringWithFormat:@"key %d %d %lu\n", e.keyCode, e.type == NSEventTypeKeyDown, (unsigned long)e.modifierFlags]);
        return nil;
    }];
    /* Then an open menu of the guest closes, as one of the Mac's would. */
    clip_watch();
    void (^leave)(NSNotification *) = ^(NSNotification *n) { (void)n, say(@"leave\n"); };
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:nil usingBlock:leave];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification object:nil queue:nil usingBlock:leave];
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidDeminiaturizeNotification object:nil queue:nil usingBlock:^(NSNotification *n) { came_back(n.object); }];
    /* macOS slows programs down whose windows nobody sees. The VM would stand still. */
    static id awake __attribute__((unused));
    awake = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:@"a virtual machine runs"];
}

/* AppKit ends a program with a crash report if it can't reach the window server. */
bool windows_possible(void) {
    mach_port_t p = 0;
    if (bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &p)) return false;
    mach_port_deallocate(mach_task_self(), p);
    return true;
}

#include "apps.h"

void windows_run(const char *vsock_dir, const char *helper) {
    static char *args[2];
    pthread_t t;
    args[0] = strdup(vsock_dir);
    args[1] = strdup(helper);
    if (!windows_possible()) {
        printf("this program may not open windows on this Mac, so the VM runs without them\n");
        nobody_looks = true;
        own_app = -1;
        sender = dispatch_queue_create("uvm.input", DISPATCH_QUEUE_SERIAL);
        pthread_create(&t, NULL, talk, args);
        dispatch_main();
    }
    set_up(false);
    if (windows_apart) own_app = -1;
    if (windows_apart && windows_first) first_beside(@(windows_first));
    /* For a try with nobody at the Mac: the whole screen for half a minute, then the windows again. */
    const char *whole_screen = getenv("UVM_WHOLE");
    whole_always = whole_screen && !strcmp(whole_screen, "always");
    if (whole_screen && !whole_always) for (int i = 0; i < 2; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (i ? 60 : 30) * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{ set_whole(!i); });
    pthread_create(&t, NULL, talk, args);
    [NSApp run];
}

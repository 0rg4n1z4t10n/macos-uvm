#pragma once

/* The guest's whole screen in one window of the Mac or in full screen, in place of a window for each of its windows. Both sides keep running as they are: only what the Mac
 * shows changes, so it can be switched at any time. */
static CGSize fitted; /* the size that the guest's screen was last asked to have, 0 for the one it started with */

/* The guest's screen takes the size of the whole view, and its first size again when the windows are back. */
static void fit_screen(void) {
    CGSize s = whole_on ? whole.contentView.bounds.size : home.size;
    s = CGSizeMake(fmax(640, floor(s.width / 2) * 2), fmax(400, floor(s.height / 2) * 2));
    if (!windows_resize || CGSizeEqualToSize(s, fitted.width ? fitted : home.size)) return;
    int dots = whole.backingScaleFactor > 1 ? 2 : 1;
    fitted = s;
    windows_resize((int)s.width * dots, (int)s.height * dots);
    say([NSString stringWithFormat:@"size %.0f %.0f %d\n", s.width, s.height, dots]);
}

static NSMenuItem *switch_entry(void) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:whole_on ? @"Show App Windows" : @"Show Whole Screen" action:@selector(switchView:) keyEquivalent:@""];
    i.target = menus;
    return i;
}

static NSMenuItem *menu_named(NSString *title) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
    i.submenu = [[NSMenu alloc] initWithTitle:title];
    i.submenu.autoenablesItems = NO;
    return i;
}

/* None of these has a shortcut, since the guest gets them all. */
static NSMenu *menu_of_whole(void) {
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *app = menu_named(@"VM"), *window = menu_named(@"Window");
    [app.submenu addItem:switch_entry()];
    [app.submenu addItem:NSMenuItem.separatorItem];
    [app.submenu addItemWithTitle:@"Hide" action:@selector(hide:) keyEquivalent:@""].target = NSApp;
    [app.submenu addItemWithTitle:@"Quit App" action:@selector(terminate:) keyEquivalent:@""].target = NSApp;
    [window.submenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@""];
    [window.submenu addItemWithTitle:@"Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@""];
    [m addItem:app];
    [m addItem:window];
    return m;
}

@interface WholeView : GuestView
@end
@implementation WholeView
- (CGRect)shownIn {
    CGSize s = self.bounds.size;
    double k = points.width && points.height ? fmin(s.width / points.width, s.height / points.height) : 0;
    return CGRectMake((s.width - points.width * k) / 2, (s.height - points.height * k) / 2, points.width * k, points.height * k);
}
- (CGPoint)place {
    CGRect r = self.shownIn;
    NSPoint p = [self convertPoint:[self.window convertPointFromScreen:NSEvent.mouseLocation] fromView:nil];
    if (r.size.width < 1) return CGPointMake(0, 0);
    double k = points.width / r.size.width, x = (p.x - r.origin.x) * k, y = (CGRectGetMaxY(r) - p.y) * k;
    return CGPointMake(fmax(0, fmin(x, points.width - 1)), fmax(0, fmin(y, points.height - 1)));
}
- (void)show {
    [CATransaction begin];
    CATransaction.disableActions = YES;
    self.front.frame = self.bounds;
    [CATransaction commit];
    if (!screen || !points.width) return;
    [self put:(__bridge id)screen at:self.shownIn];
    [self uncover:true];
}
- (void)setFrameSize:(NSSize)s {
    [super setFrameSize:s];
    [self show];
    static int changes;
    int now = ++changes;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000), dispatch_get_main_queue(), ^{ if (now == changes && whole_on) fit_screen(); });
}
- (void)resetCursorRects { if (pointer) [self addCursorRect:self.shownIn cursor:pointer]; }
@end

@interface WholeWindow : GuestWindow <NSWindowDelegate>
@end
@implementation WholeWindow
- (BOOL)windowShouldClose:(NSWindow *)w {
    set_whole(false);
    return NO;
}
- (void)windowDidExitFullScreen:(NSNotification *)n { if (!whole_on) [self orderOut:nil]; }
@end

static NSWindow *new_whole(void) {
    NSRect v = NSScreen.mainScreen.visibleFrame;
    CGSize s = points.width ? points : home.size;
    double k = fmin(1, fmin(v.size.width * 0.8 / s.width, v.size.height * 0.8 / s.height));
    WholeWindow *w = [[WholeWindow alloc] initWithContentRect:NSMakeRect(NSMidX(v) - s.width * k / 2, NSMidY(v) - s.height * k / 2, s.width * k, s.height * k)
                                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                      backing:NSBackingStoreBuffered defer:NO];
    WholeView *view = [[WholeView alloc] initWithFrame:NSMakeRect(0, 0, s.width * k, s.height * k)];
    give_layers(view, true);
    w.contentView = view;
    [w makeFirstResponder:view];
    w.title = @"macOS VM";
    w.delegate = w;
    w.releasedWhenClosed = NO;
    w.contentMinSize = NSMakeSize(640, 400);
    w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    return w;
}

/* An item of our own among those at the right of the Mac's menu bar, as long as the VM runs. */
static void show_switch(void) {
    static NSStatusItem *item;
    if (!item) {
        item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        item.button.image = [NSImage imageWithSystemSymbolName:@"macwindow.on.rectangle" accessibilityDescription:@"macOS VM"];
        if (!item.button.image) item.button.title = @"VM";
    }
    item.menu = [[NSMenu alloc] initWithTitle:@""];
    item.menu.autoenablesItems = NO;
    [item.menu addItem:switch_entry()];
}

/* The whole screen belongs to no app of the guest, so it has an icon of ours: a window on a dark tile. */
static NSImage *whole_icon(void) {
    static NSImage *i;
    return i = i ?: [NSImage imageWithSize:NSMakeSize(512, 512) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor colorWithSRGBRed:0.16 green:0.18 blue:0.24 alpha:1] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(50, 50, 412, 412) xRadius:92 yRadius:92] fill];
        [[NSColor colorWithSRGBRed:0.88 green:0.91 blue:0.96 alpha:1] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(122, 142, 268, 228) xRadius:26 yRadius:26] fill];
        [[NSColor colorWithSRGBRed:0.32 green:0.53 blue:0.95 alpha:1] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(142, 162, 228, 150) xRadius:12 yRadius:12] fill];
        return YES;
    }];
}

static void set_whole(bool on) {
    if (on == whole_on) return;
    for (GuestWindow *w in windows.allValues) {
        if (!on || !w.full) continue;
        [w toggleFullScreen:nil];
        return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ if (!w.full) set_whole(true); });
    }
    whole_on = on;
    whole = whole ?: new_whole();
    wear_icon();
    show_switch();
    [vm_item.submenu removeAllItems];
    [vm_item.submenu addItem:switch_entry()];
    note(on ? @"to the whole screen" : @"back to the windows");
    say(on ? @"whole 1\n" : @"whole 0\n");
    tell_dock();
    if (on) {
        for (NSWindow *w in windows.allValues) if (!w.isMiniaturized) [w orderOut:nil];
        NSApp.mainMenu = menu_of_whole();
        [(WholeView *)whole.contentView show];
        [whole makeKeyAndOrderFront:nil];
        fit_screen();
        return;
    }
    fit_screen();
    if (guest_menu) NSApp.mainMenu = no_app ? menu_of_whole() : guest_menu;
    if (whole.styleMask & NSWindowStyleMaskFullScreen) [whole toggleFullScreen:nil];
    else [whole orderOut:nil];
    for (NSNumber *id in order.reverseObjectEnumerator) {
        GuestView *v = (GuestView *)windows[id].contentView;
        if (v.asleep) continue;
        if (windows[id].isMiniaturized) [windows[id] deminiaturize:nil];
        [v show];
        if (v.presented) [windows[id] orderFrontRegardless];
    }
    for (NSWindow *w in windows.allValues) {
        GuestView *v = (GuestView *)w.contentView;
        if (v.asleep && !w.isMiniaturized) [w orderFrontRegardless], [w miniaturize:nil];
        else if (!v.asleep) present(v);
    }
    arrange();
}

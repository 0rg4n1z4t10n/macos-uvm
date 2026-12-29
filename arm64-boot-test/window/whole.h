#pragma once

/* The guest's whole screen in one window of the Mac or in full screen, in place of a window for each of its windows. Both sides keep running as they are: only what the Mac
 * shows changes, so it can be switched at any time. */
static CGSize fitted; /* the size that the guest's screen was last asked to have, 0 for the one it started with */

/* The top of the guest's screen is free for its menu bar. As long as nobody draws one there, the strip isn't shown and the Mac's menu bar has the menus. */
static double empty_strip(void) { return guest_draws_bar ? 0 : fmax(guest_bar, 0); }

/* The guest's screen takes the size of the whole view, and its first size again when the windows are back. */
static void fit_screen(void) {
    CGSize s = whole_on ? whole.contentView.bounds.size : home.size;
    if (whole_on) s.height += empty_strip();
    /* A program keeps the size that it read when it started for the room beside the Dock, so for a full screen window the guest's screen is that much larger. */
    if (one_full) s.width += beside_dock.width, s.height += beside_dock.height + fmax(guest_bar, 0) + 10;
    s = CGSizeMake(fmax(640, floor(s.width / 2) * 2), fmax(400, floor(s.height / 2) * 2));
    if (!windows_resize || CGSizeEqualToSize(s, fitted.width ? fitted : home.size)) return;
    int dots = home_screen().backingScaleFactor > 1 ? 2 : 1;
    fitted = s;
    windows_resize((int)s.width * dots, (int)s.height * dots);
    say([NSString stringWithFormat:@"size %.0f %.0f %d\n", s.width, s.height, dots]);
}

static NSMenuItem *switch_entry(void) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:whole_on ? @"Show App Windows" : @"Show Whole Screen" action:@selector(switchView:) keyEquivalent:@""];
    i.target = menus;
    return i;
}

static void add_clip_entry(NSMenu *m) {
    if (clip_never()) return;
    NSMenuItem *i = [m addItemWithTitle:@"Share Clipboard" action:@selector(shareClipboard:) keyEquivalent:@""];
    i.target = menus;
    i.state = clip_on() ? NSControlStateValueOn : NSControlStateValueOff;
}

static NSMenuItem *menu_named(NSString *title) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
    i.submenu = [[NSMenu alloc] initWithTitle:title];
    i.submenu.autoenablesItems = NO;
    return i;
}

/* The VM's own menu, after those of the guest's program. */
static void fill_vm_item(void) {
    [vm_item.submenu removeAllItems];
    [vm_item.submenu addItem:switch_entry()];
    add_clip_entry(vm_item.submenu);
    if (!whole_on) return;
    [vm_item.submenu addItem:NSMenuItem.separatorItem];
    [vm_item.submenu addItemWithTitle:@"Minimize Whole Screen" action:@selector(performMiniaturize:) keyEquivalent:@""].target = whole;
    [vm_item.submenu addItemWithTitle:@"Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@""].target = whole;
}

/* None of these has a shortcut, since the guest gets them all. */
static NSMenu *menu_of_whole(void) {
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *app = menu_named(@"VM"), *window = menu_named(@"Window");
    [app.submenu addItem:switch_entry()];
    add_clip_entry(app.submenu);
    [app.submenu addItem:NSMenuItem.separatorItem];
    [app.submenu addItemWithTitle:@"Hide" action:@selector(hide:) keyEquivalent:@""].target = NSApp;
    [app.submenu addItemWithTitle:@"Quit App" action:@selector(terminate:) keyEquivalent:@""].target = NSApp;
    [window.submenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@""];
    [window.submenu addItemWithTitle:@"Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@""];
    [m addItem:app];
    [m addItem:window];
    return m;
}

/* The front program's menus, unless the guest shows them itself or there's no program. */
static NSMenu *menu_now(void) { return no_app || !guest_menu || (whole_on && guest_draws_bar) ? menu_of_whole() : guest_menu; }

@interface WholeView : GuestView
@end
@implementation WholeView
- (CGRect)shownIn {
    CGSize s = self.bounds.size;
    double high = points.height - empty_strip();
    double k = points.width && high ? fmin(s.width / points.width, s.height / high) : 0;
    return CGRectMake((s.width - points.width * k) / 2, (s.height - high * k) / 2, points.width * k, high * k);
}
- (CGPoint)place {
    CGRect r = self.shownIn;
    NSPoint p = [self convertPoint:[self.window convertPointFromScreen:NSEvent.mouseLocation] fromView:nil];
    if (r.size.width < 1) return CGPointMake(0, 0);
    double k = points.width / r.size.width, x = (p.x - r.origin.x) * k, y = (CGRectGetMaxY(r) - p.y) * k + empty_strip();
    return CGPointMake(fmax(0, fmin(x, points.width - 1)), fmax(0, fmin(y, points.height - 1)));
}
- (void)show {
    [CATransaction begin];
    CATransaction.disableActions = YES;
    self.front.frame = self.bounds;
    [CATransaction commit];
    if (!screen || !points.width) return;
    CGRect r = self.shownIn;
    r.size.height *= points.height / (points.height - empty_strip());
    [self put:(__bridge id)screen at:r];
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

/* The guest's windows, each one of the Mac's again. */
static void windows_again(void) {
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

static bool whole_apart; /* another program of ours shows it (apps.h) */
static bool ask_whole(void);
static void end_whole(void);

static void set_whole(bool on) {
    if (on == whole_on) return;
    if (mine) return say(on ? @"mac whole\n" : @"mac whole 0\n");
    if (on && !whole_apart && ask_whole()) return;
    for (GuestWindow *w in windows.allValues) {
        if (!on || !w.full) continue;
        [w toggleFullScreen:nil];
        return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ if (!w.full) set_whole(true); });
    }
    whole_on = on;
    if (!whole_apart) whole = whole ?: new_whole();
    wear_icon();
    show_switch();
    fill_vm_item();
    note(on ? @"to the whole screen" : @"back to the windows");
    say(on ? @"whole 1\n" : @"whole 0\n");
    tell_all(on ? @"mac whole 1\n" : @"mac whole 0\n");
    tell_dock();
    if (on) {
        for (NSWindow *w in windows.allValues) if (!w.isMiniaturized) [w orderOut:nil];
        if (whole_apart) return;
        NSApp.mainMenu = menu_now();
        [(WholeView *)whole.contentView show];
        [whole makeKeyAndOrderFront:nil];
        fit_screen();
        return;
    }
    fit_screen();
    if (guest_menu) NSApp.mainMenu = menu_now();
    if (whole_apart) end_whole();
    else if (whole.styleMask & NSWindowStyleMaskFullScreen) [whole toggleFullScreen:nil];
    else [whole orderOut:nil];
    windows_again();
}

/* The height of the strip, and later that the guest's own menu bar is there. */
static void take_bar(NSString *line) {
    note([@"bar " stringByAppendingString:line]);
    static bool ready;
    if (!mine && !ready) {
        ready = true;
        said_at(wall_ms(), false, @"the VM's window server is there");
        if (windows_ready) windows_ready();
        if (whole_always) dispatch_async(dispatch_get_main_queue(), ^{ set_whole(true); });
    }
    if (![line isEqual:@"shows"]) guest_bar = line.doubleValue;
    else guest_draws_bar = true;
    if (!whole_on) return;
    NSApp.mainMenu = menu_now();
    fit_screen();
    [(WholeView *)whole.contentView show];
}

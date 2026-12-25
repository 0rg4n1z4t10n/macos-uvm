/* The smallest program with a window, to see whether one opens in the guest: hello [SECONDS]. */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

int main(int argc, char **argv) {
    uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    @autoreleasepool {
        int seconds = argc > 1 ? atoi(argv[1]) : 30;
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        printf("connected, %lu screens\n", (unsigned long)NSScreen.screens.count);
        for (NSScreen *s in NSScreen.screens) printf("screen %s\n", NSStringFromRect(s.frame).UTF8String);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 480, 300) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                                    backing:NSBackingStoreBuffered defer:NO];
        w.title = @"Hello from the VM";
        NSTextField *t = [NSTextField labelWithString:@"macOS in uvm"];
        t.font = [NSFont systemFontOfSize:48];
        t.frame = NSMakeRect(40, 100, 420, 80);
        [w.contentView addSubview:t];
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskKeyDown | NSEventMaskScrollWheel handler:^(NSEvent *e) {
            NSPoint p = e.locationInWindow;
            printf("got event %lu at %.0f %.0f %s\n", (unsigned long)e.type, p.x, p.y, e.type == NSEventTypeKeyDown ? e.characters.UTF8String : "");
            fflush(stdout);
            return e;
        }];
        [w makeKeyAndOrderFront:nil];
        [app activateIgnoringOtherApps:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
            printf("window %ld visible %d, %lu windows in all\n", (long)w.windowNumber, w.visible, (unsigned long)all.count);
            for (NSDictionary *d in all)
                printf("  %s %s layer %s %s\n", [d[@"kCGWindowNumber"] description].UTF8String, [d[@"kCGWindowOwnerName"] description].UTF8String,
                       [d[@"kCGWindowLayer"] description].UTF8String, [[d[@"kCGWindowBounds"] description] stringByReplacingOccurrencesOfString:@"\n" withString:@""].UTF8String);
            fflush(stdout);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
        dispatch_async(dispatch_get_main_queue(), ^{
            [w display];
            [CATransaction flush];
            printf("shown %.0f ms after main\n", (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1e6);
            fflush(stdout);
        });
        fflush(stdout);
        [app run];
    }
    return 0;
}

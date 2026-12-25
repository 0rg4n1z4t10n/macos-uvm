/* Runs in the guest beside a program with windows, started through the agent. Its output lists the windows after each change:
 *   windows N WIDTH HEIGHT (of the screen), then N lines "ID PID LAYER X Y WIDTH HEIGHT TITLE", front to back, in points from the top left corner of the screen.
 * Its input is what the host's windows get, one line each:
 *   mouse TYPE BUTTON CLICKS X Y FLAGS     scroll X Y DX DY     key CODE DOWN FLAGS     (types, codes and flags as in CGEventTypes.h) */
#import <AppKit/AppKit.h>

static NSString *listing(void) {
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableString *s = [NSMutableString string];
    CGSize screen = CGDisplayBounds(CGMainDisplayID()).size;
    int n = 0;
    for (NSDictionary *w in all) {
        CGRect r;
        if ([w[(id)kCGWindowAlpha] doubleValue] == 0 || !CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r)) continue;
        NSString *title = [w[(id)kCGWindowName] ?: w[(id)kCGWindowOwnerName] ?: @"" stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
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

static void input(const char *line) {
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
        CGEventRef e = CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 2, (int32_t)dy, (int32_t)dx);
        if (e) CGEventSetLocation(e, CGPointMake(x, y));
        post(e, 0);
    } else if (sscanf(line, "key %d %d %llu", &code, &down, &flags) == 3) {
        post(CGEventCreateKeyboardEvent(source, (CGKeyCode)code, down), flags);
    }
}

int main(void) {
    setvbuf(stdout, NULL, _IOFBF, 1 << 16);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        char line[256];
        while (fgets(line, sizeof line, stdin)) @autoreleasepool { input(line); }
        exit(0);
    });
    NSString *last = @"";
    for (;; usleep(16000)) {
        @autoreleasepool {
            NSString *now = listing();
            if ([now isEqual:last]) continue;
            last = now;
            fputs(now.UTF8String, stdout);
            fflush(stdout);
        }
    }
}

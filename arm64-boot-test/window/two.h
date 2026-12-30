#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <sys/sysctl.h>

/* The display that macOS 11's window server makes up for itself has 1920 x 1080 points with one pixel each, however fine the Mac's screen is. A display that a program makes
 * (CGVirtualDisplay) can have the Mac's size and two pixels for each point. It becomes the first one, and the other lies beside it, empty.
 * This isn't for the graphics card: macOS 11 shows a program's display there only through a part of Apple's chips (M2ScalerCSC) that a VM hasn't got. */
@interface TwoDescriptor : NSObject
@property (retain) dispatch_queue_t queue;
@property (retain) NSString *name;
@property uint32_t maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters;
@end
@interface TwoMode : NSObject
- (id)initWithWidth:(uint32_t)w height:(uint32_t)h refreshRate:(double)r;
@end
@interface TwoSettings : NSObject
@property uint32_t hiDPI;
@property (retain) NSArray *modes;
@end
@interface TwoDisplay : NSObject
- (id)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)s;
@property (readonly) uint32_t displayID;
@end

static TwoDisplay *two;
static CGDirectDisplayID two_other;

/* Its size and place, in one step for the window server. */
static int two_take(int width, int height) {
    int (*begin)(void **) = dlsym(RTLD_DEFAULT, "CGBeginDisplayConfiguration"), (*complete)(void *, uint32_t) = dlsym(RTLD_DEFAULT, "CGCompleteDisplayConfiguration");
    int (*place)(void *, uint32_t, int32_t, int32_t) = dlsym(RTLD_DEFAULT, "CGConfigureDisplayOrigin"), (*use)(void *, uint32_t, CGDisplayModeRef, void *) = dlsym(RTLD_DEFAULT, "CGConfigureDisplayWithDisplayMode");
    TwoSettings *s = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    id mode = [[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:60];
    if (!begin || !complete || !place || !use || !s || !mode) return -1;
    s.hiDPI = 1, s.modes = @[mode];
    if (![two applySettings:s]) return -2;
    void *change = NULL;
    CGDisplayModeRef wanted = NULL;
    NSArray *modes;
    for (int tries = 0; !wanted && tries < 200; tries++) {
        if (tries) usleep(5000);
        modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(two.displayID, (__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES}));
        for (id m in modes)
            if ((int)CGDisplayModeGetWidth((__bridge CGDisplayModeRef)m) == width && (int)CGDisplayModeGetHeight((__bridge CGDisplayModeRef)m) == height && (int)CGDisplayModeGetPixelWidth((__bridge CGDisplayModeRef)m) == width * 2) wanted = (__bridge CGDisplayModeRef)m;
    }
    if (!wanted) return -4;
    CGDisplayModeRef (*now)(CGDirectDisplayID) = dlsym(RTLD_DEFAULT, "CGDisplayCopyDisplayMode");
    CGDisplayModeRef is = now ? now(two.displayID) : NULL;
    /* As the only one, it's right from the start, and a change would take the window server another 0.25 s. */
    if (is && CGMainDisplayID() == two.displayID && (int)CGDisplayModeGetWidth(is) == width && (int)CGDisplayModeGetPixelWidth(is) == width * 2) return 0;
    if (begin(&change)) return -3;
    int bad = use(change, two.displayID, wanted, NULL) ?: place(change, two.displayID, 0, 0);
    /* The window server takes its own one away, or it stays, by version. */
    if (!bad) place(change, two_other, width, 0);
    return complete(change, 0) ?: bad;
}

static void two_dots(void) {
    char args[2048] = "", *at;
    size_t size = sizeof args - 1;
    int width = 0, height = 0;
    if (sysctlbyname("kern.bootargs", args, &size, NULL, 0) || !(at = strstr(args, "uvm.two=")) || sscanf(at, "uvm.two=%dx%d", &width, &height) != 2) return;
    TwoDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    if (!d) return (void)fputs("macOS makes no display for a program here\n", stderr);
    double began = CFAbsoluteTimeGetCurrent();
    two_other = CGMainDisplayID();
    d.queue = dispatch_get_global_queue(0, 0), d.name = @"uvm", d.vendorID = 0x7576, d.productID = 2, d.serialNum = 1;
    d.maxPixelsWide = (uint32_t)width * 2, d.maxPixelsHigh = (uint32_t)height * 2, /* with 7680 x 4320 it offers no mode with two pixels */ d.sizeInMillimeters = CGSizeMake(width * 25.4 / 110, height * 25.4 / 110);
    two = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    int bad = two ? two_take(width, height) : -5;
    if (bad) two = nil;
    else mirror_dots = 2;
    fprintf(stderr, "%d x %d points with two pixels each: %d, %.0f ms\n", width, height, bad, (CFAbsoluteTimeGetCurrent() - began) * 1000);
}

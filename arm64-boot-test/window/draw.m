/* Says whether drawing works: each line is a check, "right" or "WRONG" with what was seen. All checks draw red and read it back.
 *   uvm-draw metal      the graphics card without the window server: a copy, a cleared picture, one in a shared surface
 *   uvm-draw shader     a program for the card, which the compiler service has to translate first
 *   uvm-draw call NAME A B     what a function of SkyLight answers
 *   uvm-draw devices    the graphics cards that a program finds, as root and as the window server's user
 *   uvm-draw look       light or dark, and whether backgrounds should be solid
 *   uvm-draw settle     tells the window server that the user's settings are there
 *   uvm-draw opening    for 25 seconds, how much of each new window is drawn yet
 *   uvm-draw titlebar   the look that programs get, what a title bar is made of, and its color on the screen with red behind it
 *   uvm-draw keys       whether the key store answers
 *   uvm-draw window     a red window, as the window server shows it on the screen and as it keeps it */
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <mach/mach.h>

#define SIDE 64
static int wrong;
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }

static void say(const char *what, bool right, double since, NSString *seen) {
    wrong += !right;
    printf("%s: %s, %.0f ms, %s\n", what, right ? "right" : "WRONG", now() - since, seen.UTF8String);
    fflush(stdout);
}

static NSString *finish(id<MTLCommandBuffer> b) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [b addCompletedHandler:^(id<MTLCommandBuffer> c) { dispatch_semaphore_signal(done); }];
    [b commit];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC))) return [NSString stringWithFormat:@"no end after 20 s, status %lu", (unsigned long)b.status];
    return b.error ? [NSString stringWithFormat:@"status %lu, %@ %ld %@", (unsigned long)b.status, b.error.domain, (long)b.error.code, b.error.localizedDescription]
                   : [NSString stringWithFormat:@"status %lu", (unsigned long)b.status];
}

static NSString *count(const uint32_t *p, size_t n, uint32_t want, bool *right) {
    size_t same = 0;
    for (size_t i = 0; i < n; i++) same += p[i] == want;
    *right = same == n;
    return [NSString stringWithFormat:@"%zu of %zu are %08x, the first is %08x", same, n, want, p[0]];
}

#define RED 0xffff0000u
static MTLRenderPassDescriptor *red_pass(id<MTLTexture> t) {
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
    r.colorAttachments[0].texture = t;
    r.colorAttachments[0].loadAction = MTLLoadActionClear;
    r.colorAttachments[0].storeAction = MTLStoreActionStore;
    r.colorAttachments[0].clearColor = MTLClearColorMake(1, 0, 0, 1);
    return r;
}

static id<MTLTexture> picture(id<MTLDevice> d, MTLStorageMode mode, IOSurfaceRef surface) {
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:SIDE height:SIDE mipmapped:NO];
    t.storageMode = mode;
    t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    return surface ? [d newTextureWithDescriptor:t iosurface:surface plane:0] : [d newTextureWithDescriptor:t];
}

static void clear_and_read(const char *what, id<MTLDevice> d, id<MTLCommandQueue> q, id<MTLTexture> t, IOSurfaceRef surface) {
    double since = now();
    if (!t) return say(what, false, since, @"no picture was made");
    id<MTLBuffer> copy = [d newBufferWithLength:SIDE * SIDE * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> b = [q commandBuffer];
    [[b renderCommandEncoderWithDescriptor:red_pass(t)] endEncoding];
    id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(SIDE, SIDE, 1) toBuffer:copy destinationOffset:0
        destinationBytesPerRow:SIDE * 4 destinationBytesPerImage:SIDE * SIDE * 4];
    [e endEncoding];
    NSString *end = finish(b);
    bool right, also = true;
    NSString *seen = count(copy.contents, SIDE * SIDE, RED, &right);
    if (t.storageMode != MTLStorageModePrivate) {
        uint32_t *p = calloc(SIDE * SIDE, 4);
        if (surface) {
            IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL);
            for (int y = 0; y < SIDE; y++) memcpy(p + y * SIDE, (char *)IOSurfaceGetBaseAddress(surface) + (size_t)y * IOSurfaceGetBytesPerRow(surface), SIDE * 4);
            IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
        } else {
            [t getBytes:p bytesPerRow:SIDE * 4 fromRegion:MTLRegionMake2D(0, 0, SIDE, SIDE) mipmapLevel:0];
        }
        seen = [seen stringByAppendingFormat:@"; read directly %@", count(p, SIDE * SIDE, RED, &also)];
        free(p);
    }
    say(what, right && also, since, [NSString stringWithFormat:@"%@, %@", seen, end]);
}

static void metal(bool shader) {
    double since = now();
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    say("card", d != nil, since, d ? [NSString stringWithFormat:@"%@, unified memory %d", d.name, d.hasUnifiedMemory] : @"no graphics card");
    if (!d) return;
    id<MTLCommandQueue> q = [d newCommandQueue];
    bool right;
    if (!shader) {
        since = now();
        NSString *end = finish([q commandBuffer]);
        say("empty work", [end isEqual:@"status 4"], since, end);
        since = now();
        id<MTLBuffer> m = [d newBufferWithLength:SIDE * 4 options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> b = [q commandBuffer];
        id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
        [e fillBuffer:m range:NSMakeRange(0, m.length) value:0xab];
        [e endEncoding];
        end = finish(b);
        NSString *seen = count(m.contents, SIDE, 0xabababab, &right);
        say("fill", right, since, [NSString stringWithFormat:@"%@, %@", seen, end]);
        clear_and_read("red picture", d, q, picture(d, MTLStorageModeShared, NULL), NULL);
        clear_and_read("red picture of the card's own", d, q, picture(d, MTLStorageModePrivate, NULL), NULL);
        IOSurfaceRef s = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth: @SIDE, (id)kIOSurfaceHeight: @SIDE, (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
        clear_and_read("red surface", d, q, s ? picture(d, MTLStorageModeShared, s) : nil, s);
        return;
    }
    since = now();
    NSError *bad = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void red(texture2d<float, access::write> t [[texture(0)]], uint2 at [[thread_position_in_grid]]) { t.write(float4(1, 0, 0, 1), at); }"
                                        "struct corner { float4 at [[position]]; }; vertex corner over(uint i [[vertex_id]]) { return {float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1)}; }"
                                        "fragment float4 paint() { return float4(1, 0, 0, 1); }" options:nil error:&bad];
    say("translated program", l != nil, since, l ? @"made" : bad.localizedDescription ?: @"nothing");
    if (!l) return;
    since = now();
    id<MTLComputePipelineState> c = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"red"] error:&bad];
    if (!c) say("computed red", false, since, bad.localizedDescription ?: @"nothing");
    else {
        id<MTLTexture> t = picture(d, MTLStorageModeShared, NULL);
        id<MTLCommandBuffer> b = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
        [e setComputePipelineState:c];
        [e setTexture:t atIndex:0];
        [e dispatchThreadgroups:MTLSizeMake(SIDE / 8, SIDE / 8, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
        [e endEncoding];
        NSString *end = finish(b);
        uint32_t *p = calloc(SIDE * SIDE, 4);
        [t getBytes:p bytesPerRow:SIDE * 4 fromRegion:MTLRegionMake2D(0, 0, SIDE, SIDE) mipmapLevel:0];
        NSString *seen = count(p, SIDE * SIDE, RED, &right);
        say("computed red", right, since, [NSString stringWithFormat:@"%@, %@", seen, end]);
    }
    since = now();
    MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
    r.vertexFunction = [l newFunctionWithName:@"over"];
    r.fragmentFunction = [l newFunctionWithName:@"paint"];
    r.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> drawing = [d newRenderPipelineStateWithDescriptor:r error:&bad];
    if (!drawing) return say("drawn red", false, since, bad.localizedDescription ?: @"nothing");
    id<MTLTexture> t = picture(d, MTLStorageModeShared, NULL);
    MTLRenderPassDescriptor *pass = red_pass(t);
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLCommandBuffer> b = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:pass];
    [e setRenderPipelineState:drawing];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    NSString *end = finish(b);
    uint32_t *p = calloc(SIDE * SIDE, 4);
    [t getBytes:p bytesPerRow:SIDE * 4 fromRegion:MTLRegionMake2D(0, 0, SIDE, SIDE) mipmapLevel:0];
    NSString *seen = count(p, SIDE * SIDE, RED, &right);
    say("drawn red", right, since, [NSString stringWithFormat:@"%@, %@", seen, end]);
}

static bool look_at(const char *what, CGImageRef i, double since) {
    if (!i) return say(what, false, since, @"no picture"), false;
    size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i), red = 0, lit = 0;
    uint8_t *p = calloc(w * h, 4);
    CGContextRef c = CGBitmapContextCreate(p, w, h, 8, w * 4, CGColorSpaceCreateDeviceRGB(), (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), i);
    for (size_t k = 0; k < w * h; k++) {
        const uint8_t *q = p + k * 4;
        red += q[0] > 180 && q[1] < 90 && q[2] < 90;
        lit += q[0] || q[1] || q[2];
    }
    free(p);
    bool right = red > w * h / 3;
    say(what, right, since, [NSString stringWithFormat:@"%zu x %zu, %zu red, %zu not black", w, h, red, lit]);
    return right;
}

@interface Red : NSView @end
@implementation Red
- (void)drawRect:(NSRect)r { [[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1] setFill]; NSRectFill(r); }
@end

static void window(void) {
    double since = now();
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    CGRect at = CGRectMake(200, 200, 300, 200);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:at styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    w.contentView = [[Red alloc] initWithFrame:NSMakeRect(0, 0, at.size.width, at.size.height)];
    w.level = NSFloatingWindowLevel;
    [w orderFrontRegardless];
    [w display];
    [CATransaction flush];
    /* Not in the headers since macOS 15, but still in the library. */
    CGImageRef (*list)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    int before = wrong;
    for (int i = 0; i < 2; i++) {
        wrong = before;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:i ? 4 : 1]];
        CGRect there = CGRectMake(200, NSScreen.screens.firstObject.frame.size.height - 400, 300, 200);
        bool right = look_at(i ? "red window on the screen, later" : "red window on the screen", list ? list(there, kCGWindowListOptionOnScreenOnly, 0, 0) : NULL, since);
        right &= look_at(i ? "red window by itself, later" : "red window by itself", list ? list(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)w.windowNumber, kCGWindowImageBoundsIgnoreFraming) : NULL, since);
        if (right) return;
    }
}

/* How much of a new window is there yet, by itself and on the screen, whenever that changes. */
static void opening(void) {
    CGImageRef (*list)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    NSMutableDictionary *last = [NSMutableDictionary dictionary];
    double since = now();
    bool first = true;
    while (now() - since < 25000) {
        @autoreleasepool {
            for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, 0))) {
                NSNumber *id = w[(__bridge NSString *)kCGWindowNumber];
                if ([w[(__bridge NSString *)kCGWindowLayer] intValue] || (first && (last[id] = @""))) continue;
                if ([last[id] isEqual:@""]) continue;
                CGRect r;
                CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(__bridge NSString *)kCGWindowBounds], &r);
                NSMutableString *t = [NSMutableString stringWithFormat:@"%@ %.0fx%.0f at %.0f %.0f alpha %@", id, r.size.width, r.size.height, r.origin.x, r.origin.y, w[@"kCGWindowAlpha"]];
                for (int k = 0; k < 2; k++) {
                    CGImageRef i = k ? list(r, kCGWindowListOptionOnScreenOnly, 0, 0) : list(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)id.intValue, kCGWindowImageBoundsIgnoreFraming);
                    size_t n = 0, clear = 0, dark = 0;
                    uint32_t p[64 * 64] = {0};
                    CGContextRef c = CGBitmapContextCreate(p, 64, 64, 8, 256, CGColorSpaceCreateDeviceRGB(), (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
                    if (i) CGContextDrawImage(c, CGRectMake(0, 0, 64, 64), i), CGImageRelease(i);
                    CGContextRelease(c);
                    for (; n < 64 * 64; n++) clear += p[n] >> 24 < 20, dark += (p[n] & 0xf8f8f8) == 0;
                    [t appendFormat:@", %s %2zu%% clear %2zu%% black", k ? "screen" : "itself", clear * 100 / n, dark * 100 / n];
                }
                if (![t isEqual:last[id]]) printf("%.2f %s\n", (now() - since) / 1000, t.UTF8String), fflush(stdout);
                last[id] = t;
            }
            first = false;
        }
        usleep(15000);
    }
}

static NSString *names(NSArray *filters) {
    NSMutableArray *n = [NSMutableArray array];
    for (id f in [filters isKindOfClass:NSArray.class] ? filters : @[]) [n addObject:[[f valueForKey:@"name"] description] ?: @"?"];
    return n.count ? [n componentsJoinedByString:@" "] : @"-";
}

static void layers(CALayer *l, int depth) {
    static int lines;
    if (lines++ > 60) return;
    CGRect r = l.frame;
    id contents = l.contents, mix = [l valueForKey:@"compositingFilter"];
    printf("  %*s%s %.0f x %.0f, opacity %s%s, color %s, contents %s, filters %s, behind %s, mix %s\n", depth * 2, "", NSStringFromClass(l.class).UTF8String, r.size.width, r.size.height,
           [[l valueForKey:@"opacity"] description].UTF8String, [[[l valueForKey:@"hidden"] description] isEqual:@"1"] ? " hidden" : "", l.backgroundColor ? "yes" : "no",
           contents ? NSStringFromClass([contents class]).UTF8String : "none", names([l valueForKey:@"filters"]).UTF8String, names([l valueForKey:@"backgroundFilters"]).UTF8String,
           mix ? [mix description].UTF8String : "-");
    for (CALayer *k in l.sublayers) layers(k, depth + 1);
}

/* Each change of the pointer for 10 s. HIDE: hides it first. */
static void cursor(bool hide) {
    int (*seed)(void) = dlsym(RTLD_DEFAULT, "SLSCurrentCursorSeed"), (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID"), (*set)(int, int, CFStringRef, CFTypeRef) = dlsym(RTLD_DEFAULT, "SLSSetConnectionProperty");
    if (hide) printf("in the background %d, hidden %d\n", set(me(), me(), (__bridge CFStringRef)@"SetsCursorInBackground", kCFBooleanTrue), CGDisplayHideCursor(CGMainDisplayID()));
    NSString *last = nil;
    for (int i = 0; i < 500; i++, usleep(20000)) {
        @autoreleasepool {
            NSCursor *c = NSCursor.currentSystemCursor;
            CGEventRef e = CGEventCreate(NULL);
            CGPoint p = CGEventGetLocation(e);
            CFRelease(e);
            NSString *now = [NSString stringWithFormat:@"seed %d, %.0f x %.0f, hot spot %.0f %.0f, visible %d", seed(), c.image.size.width, c.image.size.height, c.hotSpot.x, c.hotSpot.y, CGCursorIsVisible()];
            if (![now isEqual:last]) printf("%.2f at %.0f %.0f: %s\n", i * .02, p.x, p.y, now.UTF8String), fflush(stdout);
            last = now;
        }
    }
}

static void look(void) {
    bool (*base)(const char *) = dlsym(RTLD_DEFAULT, "os_variant_is_basesystem");
    printf("counts as recovery: %d\n", base ? base("com.apple.WindowServer") : -1);
    NSApplication *app = NSApplication.sharedApplication;
    printf("a swipe goes to the page before: %s\n", NSEvent.swipeTrackingFromScrollEventsEnabled ? "yes" : "no");
    printf("look %s, solid backgrounds %s\n", [[app valueForKeyPath:@"effectiveAppearance.name"] description].UTF8String,
           [[[NSClassFromString(@"NSWorkspace") valueForKey:@"sharedWorkspace"] valueForKey:@"accessibilityDisplayShouldReduceTransparency"] description].UTF8String);
}

static void titlebar(bool dark) {
    NSApplication *app = NSApplication.sharedApplication;
    if (dark) [app setValue:((id (*)(id, SEL, id))objc_msgSend)(NSClassFromString(@"NSAppearance"), NSSelectorFromString(@"appearanceNamed:"), @"NSAppearanceNameDarkAqua") forKey:@"appearance"];
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    double high = NSScreen.screens.firstObject.frame.size.height;
    NSWindow *red = [[NSWindow alloc] initWithContentRect:CGRectMake(1000, 200, 500, 400) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    red.contentView = [[Red alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:CGRectMake(1050, 250, 400, 250) styleMask:15 backing:NSBackingStoreBuffered defer:NO];
    w.title = @"uvm title";
    for (NSWindow *x in @[red, w]) x.level = NSFloatingWindowLevel, [x orderFrontRegardless], [x display];
    [CATransaction flush];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.5]];
    look();
    CGImageRef (*list)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    CGRect f = w.frame, bar = CGRectMake(f.origin.x + 100, high - f.origin.y - f.size.height + 2, 200, 24), body = CGRectMake(f.origin.x + 100, high - f.origin.y - 100, 200, 50);
    for (int k = 0; k < 2; k++) {
        CGImageRef i = list ? list(k ? body : bar, kCGWindowListOptionOnScreenOnly, 0, 0) : NULL;
        if (!i) { puts("no picture"); break; }
        size_t n = CGImageGetWidth(i), m = CGImageGetHeight(i);
        uint8_t *p = calloc(n * m, 4);
        CGContextDrawImage(CGBitmapContextCreate(p, n, m, 8, n * 4, CGColorSpaceCreateDeviceRGB(), (CGBitmapInfo)kCGImageAlphaNoneSkipLast), CGRectMake(0, 0, n, m), i);
        unsigned long sum[3] = {0}, reds = 0;
        for (size_t q = 0; q < n * m; q++) {
            for (int c = 0; c < 3; c++) sum[c] += p[q * 4 + c];
            reds += p[q * 4] > 180 && p[q * 4 + 1] < 90 && p[q * 4 + 2] < 90;
        }
        printf("the %s: average color %lu %lu %lu, %lu of %zu points show the red window behind\n", k ? "body" : "title bar", sum[0] / (n * m), sum[1] / (n * m), sum[2] / (n * m), reds, n * m);
    }
    layers([[w.contentView valueForKey:@"superview"] valueForKey:@"layer"], 0);
}

/* Opens the key store as containermanagerd does. Apps with a sandbox wait for that, so an open that never returns holds up all of them. */
static void keys(void) {
    void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW), *bag = dlopen("/System/Library/PrivateFrameworks/MobileKeyBag.framework/MobileKeyBag", RTLD_NOW);
    CFDictionaryRef (*named)(const char *) = dlsym(kit, "IOServiceMatching");
    uint32_t (*find)(uint32_t, CFDictionaryRef) = dlsym(kit, "IOServiceGetMatchingService");
    int (*open_it)(uint32_t, uint32_t, uint32_t, uint32_t *) = dlsym(kit, "IOServiceOpen");
    int (*locked)(CFDictionaryRef) = dlsym(bag, "MKBGetDeviceLockState");
    for (NSString *name in @[@"AppleKeyStore", @"AppleVirtualPlatformXART", @"AppleFDEKeyStore"]) printf("key store: %s is %s\n", name.UTF8String, find(0, named(name.UTF8String)) ? "there" : "missing");
    __block double since = now();
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        uint32_t client = 0;
        int bad = open_it(find(0, named("AppleKeyStore")), mach_task_self(), 0, &client);
        printf("key store: open answered %#x after %.0f ms\n", bad, now() - since);
        since = now();
        if (locked) bad = locked(NULL), printf("key store: lock state %d after %.0f ms\n", bad, now() - since);
        dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC))) wrong++, printf("key store: NO ANSWER within 8 s\n");
    fflush(stdout);
}

/* A function of the window server's client library that no header has, with our connection and two numbers, or with the second alone if the first is negative. */
static void call(const char *name, int a, int b) {
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    int (*me)(void) = dlsym(sky, "SLSMainConnectionID"), (*f)(int, int, int) = dlsym(sky, name);
    if (!me || !f) printf("%s isn't there\n", name);
    else printf("%s answered %d\n", name, a < 0 ? (me(), ((int (*)(int))f)(b)) : f(me(), a, b));
}

/* What loginwindow does at a login: SkyLight reads the user's settings of the displays and hands them to the window server, which may put its first set-up of the displays off until then. */
static void settle(void) {
    void (*tell)(void) = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSSetPerUserConfigurationData");
    int (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    double t = now();
    if (!me || !tell) return (void)puts("SLSSetPerUserConfigurationData isn't there");
    me();
    tell();
    printf("the window server got the settings of the user after %.0f ms\n", now() - t);
}

/* One option of the window server's debugging after the other. One of them drops the pictures that it still counts as under way. */
static void options(uint32_t from, uint32_t to) {
    int (*set)(uint32_t) = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSSetDebugOptions");
    int (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    if (!me || !set) return (void)puts("SLSSetDebugOptions isn't there");
    me();
    for (uint32_t n = from; n <= to; n++) {
        printf("%.0f option %#x answered %d\n", now(), n, set(n));
        fflush(stdout);
        usleep(300000);
    }
}

/* Two windows as tabs of one, as Terminal makes them for Cmd+T. */
static void tabs(bool dark) {
    NSApplication *app = NSApplication.sharedApplication;
    if (dark) [app setValue:((id (*)(id, SEL, id))objc_msgSend)(NSClassFromString(@"NSAppearance"), NSSelectorFromString(@"appearanceNamed:"), @"NSAppearanceNameDarkAqua") forKey:@"appearance"];
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    NSWindow *w[2];
    for (int i = 0; i < 2; i++) w[i] = [[NSWindow alloc] initWithContentRect:CGRectMake(300, 300, 400, 250) styleMask:15 backing:NSBackingStoreBuffered defer:NO], w[i].title = i ? @"two" : @"one";
    [w[0] orderFrontRegardless];
    ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(w[0], NSSelectorFromString(@"addTabbedWindow:ordered:"), w[1], 1);
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
    printf("two tabs, %s look: no crash\n", dark ? "dark" : "usual");
}

/* The menus of a program, as accessibility tells them, and one of them chosen. */
static int32_t (*ax_get)(CFTypeRef, CFTypeRef, CFTypeRef *), (*ax_act)(CFTypeRef, CFTypeRef);
static id ax(id of, NSString *what) {
    CFTypeRef v = NULL;
    return ax_get((__bridge CFTypeRef)of, (__bridge CFTypeRef)what, &v) ? nil : CFBridgingRelease(v);
}
static void menus(id item, int depth, NSString *choose) {
    NSString *title = ax(item, @"AXTitle");
    printf("%*s%s '%s' key '%s' enabled %s\n", depth * 2, "", [ax(item, @"AXRole") UTF8String], title.UTF8String ?: "", [[ax(item, @"AXMenuItemCmdChar") description] UTF8String] ?: "", [[ax(item, @"AXEnabled") description] UTF8String] ?: "?");
    if (choose && [title isEqual:choose]) printf("chosen: %d\n", ax_act((__bridge CFTypeRef)item, (__bridge CFTypeRef)@"AXPress"));
    if (depth < 6) for (id k in ax(item, @"AXChildren")) menus(k, depth + 1, choose);
}
static void menu(int pid, NSString *choose) {
    void *lib = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW);
    CFTypeRef (*app)(int) = dlsym(lib, "AXUIElementCreateApplication");
    ax_get = dlsym(lib, "AXUIElementCopyAttributeValue"), ax_act = dlsym(lib, "AXUIElementPerformAction");
    double t = now();
    id a = CFBridgingRelease(app(pid));
    CFTypeRef bar = NULL;
    printf("menu bar: %d\n", ax_get((__bridge CFTypeRef)a, (__bridge CFTypeRef)@"AXMenuBar", &bar));
    if (bar) menus(CFBridgingRelease(bar), 0, choose);
    printf("%.0f ms\n", now() - t);
}

/* Asks a program for the menu of its Dock icon, message 97005, and prints it. */
static void app_menu(mach_port_t app) {
    mach_port_t reply = mig_get_reply_port();
    union { mach_msg_header_t h; struct { mach_msg_header_t h; mach_msg_body_t body; mach_msg_ool_descriptor_t data; uint32_t rest[64]; } got; } m = {
        .h = {MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE), sizeof(mach_msg_header_t), app, reply, 0, 97005}};
    double t = now();
    kern_return_t bad = mach_msg(&m.h, MACH_SEND_MSG | MACH_RCV_MSG | MACH_SEND_TIMEOUT | MACH_RCV_TIMEOUT, sizeof m.h, sizeof m, reply, 10000, MACH_PORT_NULL);
    printf("the app's Dock menu: status %#x, answer %d, %u bytes, %.0f ms\n", bad, m.h.msgh_id, m.h.msgh_size, now() - t);
    if (bad || !(m.h.msgh_bits & MACH_MSGH_BITS_COMPLEX)) return;
    NSData *d = [NSData dataWithBytes:m.got.data.address length:m.got.data.size];
    NSError *e = nil;
    id list = [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:&e];
    const uint8_t *raw = d.bytes;
    size_t end = d.length;
    while (end && !raw[end - 1]) end--;
    for (size_t i = 0; !list && i < end && i < 6000; i += 32) {
        for (size_t k = i; k < i + 32; k++) printf("%02x%s", k < d.length ? raw[k] : 0, k % 4 == 3 ? " " : "");
        for (size_t k = i; k < i + 32 && k < d.length; k++) putchar(raw[k] >= 32 && raw[k] < 127 ? raw[k] : '.');
        puts("");
    }
    printf("%u bytes, rest %x %x %x %x\n%s\n", m.got.data.size, m.got.rest[0], m.got.rest[1], m.got.rest[2], m.got.rest[3], [[list ?: e ?: d description] UTF8String]);
}

/* Takes the Dock's name and prints what programs tell it, each message answered with "done". */
static void listen_as_dock(int seconds) {
    kern_return_t (*add)(mach_port_t, const char *, mach_port_t) = dlsym(RTLD_DEFAULT, "bootstrap_register");
    mach_port_t boot = MACH_PORT_NULL, port = MACH_PORT_NULL;
    task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &boot);
    mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port);
    mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND);
    printf("the Dock's name: %d\n", add ? add(boot, "com.apple.dock.server", port) : -1);
    fflush(stdout);
    mach_port_t app = MACH_PORT_NULL;
    double next = 0;
    for (double end = now() + seconds * 1000; now() < end;) {
        if (app && now() > next) app_menu(app), fflush(stdout), next = now() + 20000;
        union { mach_msg_header_t h; uint32_t w[2048]; uint8_t b[8192]; } m = {0};
        kern_return_t bad = mach_msg(&m.h, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof m, port, 1000, MACH_PORT_NULL);
        if (bad == MACH_RCV_TIMED_OUT) continue;
        printf("message %d, status %#x, %u bytes, bits %#x, %u parts\n", m.h.msgh_id, bad, m.h.msgh_size, m.h.msgh_bits, m.h.msgh_bits & MACH_MSGH_BITS_COMPLEX ? m.w[6] : 0);
        for (uint32_t i = 24; i < m.h.msgh_size && i < 24 + 256; i += 4) printf("%08x%c", m.w[i / 4], i % 32 == 20 ? '\n' : ' ');
        puts("");
        fflush(stdout);
        if (m.h.msgh_size == 56 && m.h.msgh_bits & MACH_MSGH_BITS_COMPLEX && ((mach_msg_port_descriptor_t *)&m.w[7])->type == MACH_MSG_PORT_DESCRIPTOR) app = ((mach_msg_port_descriptor_t *)&m.w[7])->name, next = now() + 5000;
        if (!m.h.msgh_remote_port) continue;
        struct { mach_msg_header_t h; NDR_record_t ndr; kern_return_t code; } r = {{MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(m.h.msgh_bits), 0), sizeof r, m.h.msgh_remote_port, MACH_PORT_NULL, 0, m.h.msgh_id + 100},
                                                                                     NDR_record, 0};
        bad = mach_msg(&r.h, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof r, 0, MACH_PORT_NULL, 1000, MACH_PORT_NULL);
        if (bad) printf("answer: %#x\n", bad);
    }
}

/* Where programs think the Dock is, which keeps zoomed windows off it. With a rectangle: says that it is there. */
static void dock(int argc, char **argv) {
    int (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID"), (*get)(int, CGRect *, int *) = dlsym(RTLD_DEFAULT, "SLSGetDockRectWithReason");
    int (*set)(int, CGRect, int) = dlsym(RTLD_DEFAULT, "SLSSetDockRectWithReason"), reason = -1;
    CGRect r = CGRectNull;
    printf("there: %s %s %s\n", me ? "me" : "-", get ? "get" : "-", set ? "set" : "-");
    if (argc > 6 && set) printf("set: %d\n", set(me(), CGRectMake(atof(argv[2]), atof(argv[3]), atof(argv[4]), atof(argv[5])), atoi(argv[6])));
    if (get) printf("get: %d", get(me(), &r, &reason)), printf(" %.0f %.0f %.0f %.0f reason %d\n", r.origin.x, r.origin.y, r.size.width, r.size.height, reason);
    NSRect f = NSScreen.mainScreen.frame, v = NSScreen.mainScreen.visibleFrame;
    printf("screen %.0f %.0f %.0f %.0f visible %.0f %.0f %.0f %.0f\n", f.origin.x, f.origin.y, f.size.width, f.size.height, v.origin.x, v.origin.y, v.size.width, v.size.height);
}

static void devices(void) {
    void *(*all)(void) = dlsym(RTLD_DEFAULT, "MTLCopyAllDevices");
    for (int k = 0; k < 2; k++) {
        if (k && setuid(88)) return perror("setuid");
        double t = now();
        NSArray *found = all ? (__bridge NSArray *)all() : nil;
        long n = found ? (long)found.count : -1;
        id<MTLDevice> d = found.firstObject;
        printf("user %d finds %ld graphics cards in %.0f ms %s\n", getuid(), n, now() - t, d.name.UTF8String ?: "");
    }
}

/* What Network.framework says of the network, which WebKit and NSURLSession go by. */
static void network_path(void) {
    void *lib = dlopen("/System/Library/Frameworks/Network.framework/Network", RTLD_NOW);
    id (*make)(void) = dlsym(lib, "nw_path_monitor_create");
    void (*to)(id, dispatch_queue_t) = dlsym(lib, "nw_path_monitor_set_queue"), (*each)(id, void (^)(id)) = dlsym(lib, "nw_path_monitor_set_update_handler"), (*start)(id) = dlsym(lib, "nw_path_monitor_start");
    int (*status)(id) = dlsym(lib, "nw_path_get_status"), (*reason)(id) = dlsym(lib, "nw_path_get_unsatisfied_reason");
    bool (*v4)(id) = dlsym(lib, "nw_path_has_ipv4"), (*dns)(id) = dlsym(lib, "nw_path_has_dns");
    if (!make || !to || !each || !start || !status) return (void)puts("no Network.framework");
    id m = CFBridgingRelease((__bridge CFTypeRef)make());
    to(m, dispatch_get_global_queue(0, 0));
    each(m, ^(id path) {
        printf("path: %s, reason %d, IPv4 %d, names %d: %s\n", (const char *[]){"invalid", "satisfied", "unsatisfied", "satisfiable"}[status(path) & 3], reason ? reason(path) : -1, v4 ? v4(path) : -1,
               dns ? dns(path) : -1, [path description].UTF8String);
        fflush(stdout);
    });
    start(m);
    sleep(2);
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "as-dock")) return listen_as_dock(atoi(argv[2])), 0;
    if (argc >= 2 && !strcmp(argv[1], "dock")) return dock(argc, argv), 0;
    if (argc >= 3 && !strcmp(argv[1], "menu")) return menu(atoi(argv[2]), argc > 3 ? @(argv[3]) : nil), 0;
    if (argc == 4 && !strcmp(argv[1], "options")) return options((uint32_t)strtoul(argv[2], NULL, 0), (uint32_t)strtoul(argv[3], NULL, 0)), 0;
    if (argc >= 5 && !strcmp(argv[1], "call")) return call(argv[2], atoi(argv[3]), atoi(argv[4])), 0;
    for (int i = 1; i < argc; i++) {
        if (argv[i][0] == '-') { i++; continue; } /* a setting for this program alone, such as -AppleInterfaceStyle Dark */
        @autoreleasepool {
            if (!strcmp(argv[i], "metal")) metal(false);
            else if (!strcmp(argv[i], "shader")) metal(true);
            else if (!strcmp(argv[i], "window")) window();
            else if (!strcmp(argv[i], "keys")) keys();
            else if (!strcmp(argv[i], "path")) network_path();
            else if (!strcmp(argv[i], "devices")) devices();
            else if (!strcmp(argv[i], "titlebar")) titlebar(false);
            else if (!strcmp(argv[i], "titlebar-dark")) titlebar(true);
            else if (!strcmp(argv[i], "look")) look();
            else if (!strcmp(argv[i], "cursor")) cursor(false);
            else if (!strcmp(argv[i], "cursor-hidden")) cursor(true);
            else if (!strcmp(argv[i], "opening")) opening();
            else if (!strcmp(argv[i], "settle")) settle();
            else if (!strcmp(argv[i], "tabs")) tabs(false);
            else if (!strcmp(argv[i], "tabs-dark")) tabs(true);
            else return 64;
        }
    }
    return wrong != 0;
}

#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOSurface/IOSurfaceRef.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <math.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <unistd.h>

/* On arm64, the window server of macOS 11.0 to 11.3 never opens a screen without a graphics card. It draws for a display of its own, so what is drawn there is copied into the
 * memory of ours, which the host shows. */
enum { MIRROR_PICTURE = 110, MIRROR_COMPLETE = 0, MIRROR_DIRTY = 2 };
static uint8_t *mirror_to;
static size_t mirror_line;
static int mirror_height, mirror_dots = 1;

static uint8_t *mirror_memory(size_t need) {
    void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
    CFDictionaryRef (*named)(const char *) = dlsym(kit, "IOServiceMatching");
    mach_port_t (*find)(mach_port_t, CFDictionaryRef) = dlsym(kit, "IOServiceGetMatchingService"), connection = 0;
    kern_return_t (*open)(mach_port_t, task_port_t, uint32_t, mach_port_t *) = dlsym(kit, "IOServiceOpen");
    kern_return_t (*map)(mach_port_t, uint32_t, task_port_t, mach_vm_address_t *, mach_vm_size_t *, uint32_t) = dlsym(kit, "IOConnectMapMemory64") ?: dlsym(kit, "IOConnectMapMemory");
    if (!named || !find || !open || !map || find(0, named("IOAccelerator"))) return NULL;
    mach_port_t screen = find(0, named("IOFramebuffer"));
    mach_vm_address_t at = 0;
    mach_vm_size_t size = 0;
    if (!screen) return NULL;
    kern_return_t bad = open(screen, mach_task_self(), 0, &connection) ?: map(connection, MIRROR_PICTURE, mach_task_self(), &at, &size, 1);
    if (bad || size < need) return fprintf(stderr, "our screen can't be drawn on: %#x, %llu bytes of %zu\n", bad, size, need), NULL;
    return (uint8_t *)at;
}

static CGImageRef (*mirror_take)(CGDirectDisplayID, CGRect);

/* While the guest has the file /private/tmp/uvm-mirror: what each change costs, one line a second. */
static double mirror_took, mirror_turned, mirror_put;
static double mirror_ms(uint64_t span) {
    int64_t ticks = (int64_t)span;
    static mach_timebase_info_data_t base;
    if (!base.denom) mach_timebase_info(&base);
    return (double)ticks * base.numer / base.denom / 1e6;
}
static void mirror_note(uint64_t drawn, uint64_t called, uint64_t done, double pixels) {
    static struct { int n; double wait, took, turned, put, all, most, pixels; } now;
    static uint64_t since;
    static double used;
    if (!since) since = called;
    now.n++, now.wait += mirror_ms(called - drawn), now.took += mirror_took, now.turned += mirror_turned, now.put += mirror_put, now.all += mirror_ms(done - drawn), now.most = MAX(now.most, mirror_ms(done - drawn)), now.pixels += pixels;
    mirror_took = mirror_turned = mirror_put = 0;
    if (mirror_ms(done - since) < 1000) return;
    struct rusage u;
    getrusage(RUSAGE_SELF, &u);
    double cpu = (double)(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + (double)(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000;
    fprintf(stderr, "mirror: %d changes in %.0f ms, %.0f pixels each; from macOS's stamp %.2f ms to us, %.2f ms to get it, %.2f ms to turn it into ours, %.2f ms to copy it, %.2f ms in all, %.2f at most; %.0f ms of processor\n", now.n,
            mirror_ms(done - since), now.pixels / now.n, now.wait / now.n, now.took / now.n, now.turned / now.n, now.put / now.n, now.all / now.n, now.most, cpu - used);
    used = cpu, since = done;
    memset(&now, 0, sizeof now);
}

/* The stream tells what changed, but on these versions its own picture stays empty. A still picture of the same part has everything. */
static void mirror_copy(CGDirectDisplayID display, CGRect r) {
    /* The screen's memory is a device's: a copy has to begin and end at a multiple of 16 bytes there. */
    long left = MAX(0, (long)floor(r.origin.x)) & ~15l, right = MIN((long)mirror_line / 4, ((long)ceil(r.origin.x + r.size.width) + 15) & ~15l);
    long top = MAX(0, (long)floor(r.origin.y)), bottom = MIN(mirror_height, (long)ceil(r.origin.y + r.size.height));
    if (mirror_dots == 2) top &= ~1l, bottom = MIN(mirror_height, (bottom + 1) & ~1l);
    if (left >= right || top >= bottom) return;
    uint64_t t0 = mach_absolute_time();
    CGImageRef i = mirror_take(display, CGRectMake((double)left / mirror_dots, (double)top / mirror_dots, (double)(right - left) / mirror_dots, (double)(bottom - top) / mirror_dots));
    uint64_t got = mach_absolute_time();
    if (!i) return;
    size_t w = (size_t)(right - left), h = (size_t)(bottom - top), line = CGImageGetBytesPerRow(i);
    uint32_t order = CGImageGetBitmapInfo(i) & kCGBitmapByteOrderMask, alpha = CGImageGetBitmapInfo(i) & kCGBitmapAlphaInfoMask;
    /* The picture's own bytes, where they are as ours. Else CoreGraphics turns them into ours. */
    const uint8_t *from = NULL;
    static uint8_t *own;
    bool same = CGImageGetWidth(i) == w && CGImageGetHeight(i) == h && CGImageGetBitsPerPixel(i) == 32 && CGImageGetBitsPerComponent(i) == 8 && order == kCGBitmapByteOrder32Little &&
                (alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaPremultipliedFirst);
    CFDataRef all = same ? CGDataProviderCopyData(CGImageGetDataProvider(i)) : NULL;
    if (all && (size_t)CFDataGetLength(all) >= line * h) from = CFDataGetBytePtr(all);
    if (!from) {
        static CGColorSpaceRef rgb;
        if (!rgb) rgb = CGColorSpaceCreateDeviceRGB(), own = malloc(mirror_line * (size_t)mirror_height);
        CGContextRef c = own ? CGBitmapContextCreate(own, w, h, 8, line = w * 4, rgb, (CGBitmapInfo)(kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little)) : NULL;
        if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), i), CGContextRelease(c), from = own;
    }
    uint64_t t1 = mach_absolute_time();
    for (size_t y = 0; from && y < h; y++) memcpy(mirror_to + ((size_t)top + y) * mirror_line + left * 4, from + y * line, w * 4);
    static bool said;
    if (!said) said = true, fprintf(stderr, "macOS's picture %s\n", from == own ? "is turned into ours" : "is as ours");
    if (all) CFRelease(all);
    CGImageRelease(i);
    mirror_took += mirror_ms(got - t0), mirror_turned += mirror_ms(t1 - got), mirror_put += mirror_ms(mach_absolute_time() - t1);
}

static void mirror_begin(void) {
    CGDirectDisplayID display = CGMainDisplayID();
    CGRect whole = CGDisplayBounds(display);
    whole = CGRectMake(0, 0, whole.size.width * mirror_dots, whole.size.height * mirror_dots);
    size_t w = (size_t)whole.size.width, h = (size_t)whole.size.height;
    if (!(mirror_to = mirror_memory(w * h * 4))) return;
    mirror_line = w * 4, mirror_height = (int)h;
    typedef void (^handler)(int32_t, uint64_t, IOSurfaceRef, const void *);
    CFTypeRef (*make)(CGDirectDisplayID, size_t, size_t, int32_t, CFDictionaryRef, dispatch_queue_t, handler) = dlsym(RTLD_DEFAULT, "CGDisplayStreamCreateWithDispatchQueue");
    int32_t (*start)(CFTypeRef) = dlsym(RTLD_DEFAULT, "CGDisplayStreamStart");
    const CGRect *(*changed)(const void *, int32_t, size_t *) = dlsym(RTLD_DEFAULT, "CGDisplayStreamUpdateGetRects");
    CFStringRef *pointer = dlsym(RTLD_DEFAULT, "kCGDisplayStreamShowCursor"), *often = dlsym(RTLD_DEFAULT, "kCGDisplayStreamMinimumFrameTime");
    mirror_take = dlsym(RTLD_DEFAULT, "CGDisplayCreateImageForRect");
    if (!mirror_take || !make || !start || !changed || !pointer || !often) return (void)fputs("macOS doesn't hand over what it draws\n", stderr);
    static CFTypeRef stream;
    static bool any;
    stream = make(display, w, h, 'BGRA', (__bridge CFDictionaryRef)@{(__bridge id)*pointer: @NO, (__bridge id)*often: @0},
                  dispatch_queue_create("uvm.mirror", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0)), ^(int32_t status, uint64_t time, IOSurfaceRef from, const void *update) {
                      if (status != MIRROR_COMPLETE || !from) return;
                      uint64_t called = mach_absolute_time();
                      size_t count = 0;
                      const CGRect *parts = any && update ? changed(update, MIRROR_DIRTY, &count) : NULL;
                      if (!parts) mirror_copy(display, whole);
                      for (size_t i = 0; parts && i < count; i++) mirror_copy(display, parts[i]);
                      if (!access("/private/tmp/uvm-mirror", F_OK)) {
                          double pixels = parts ? 0 : whole.size.width * whole.size.height;
                          for (size_t i = 0; parts && i < count; i++) pixels += parts[i].size.width * parts[i].size.height;
                          mirror_note(time, called, mach_absolute_time(), pixels);
                      }
                      if (!any) any = true, fputs("the first picture of macOS's own display is on our screen\n", stderr);
                  });
    int32_t bad = stream ? start(stream) : -1;
    fprintf(stderr, "macOS draws for a display of its own, %zu x %zu, which is copied to our screen: %d\n", w, h, bad);
}

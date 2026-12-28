#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOSurface/IOSurfaceRef.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <math.h>

/* On arm64, the window server of macOS 11.0 to 11.3 never opens a screen without a graphics card. It draws for a display of its own, so what is drawn there is copied into the
 * memory of ours, which the host shows. */
enum { MIRROR_PICTURE = 110, MIRROR_COMPLETE = 0, MIRROR_DIRTY = 2 };
static uint8_t *mirror_to;
static size_t mirror_line;
static int mirror_height;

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

/* The stream tells what changed, but on these versions its own picture stays empty. A still picture of the same part has everything. */
static void mirror_copy(CGDirectDisplayID display, CGRect r) {
    /* The screen's memory is a device's: a copy has to begin and end at a multiple of 16 bytes there. */
    long left = MAX(0, (long)floor(r.origin.x)) & ~15l, right = MIN((long)mirror_line / 4, ((long)ceil(r.origin.x + r.size.width) + 15) & ~15l);
    long top = MAX(0, (long)floor(r.origin.y)), bottom = MIN(mirror_height, (long)ceil(r.origin.y + r.size.height));
    if (left >= right || top >= bottom) return;
    CGImageRef i = mirror_take(display, CGRectMake(left, top, right - left, bottom - top));
    if (!i) return;
    size_t w = (size_t)(right - left), h = (size_t)(bottom - top);
    static CGColorSpaceRef rgb;
    if (!rgb) rgb = CGColorSpaceCreateDeviceRGB();
    uint8_t *p = malloc(w * h * 4);
    CGContextRef c = p ? CGBitmapContextCreate(p, w, h, 8, w * 4, rgb, (CGBitmapInfo)(kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little)) : NULL;
    if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), i);
    for (size_t y = 0; c && y < h; y++) memcpy(mirror_to + ((size_t)top + y) * mirror_line + left * 4, p + y * w * 4, w * 4);
    if (c) CGContextRelease(c);
    free(p);
    CGImageRelease(i);
}

static void mirror_begin(void) {
    CGDirectDisplayID display = CGMainDisplayID();
    CGRect whole = CGDisplayBounds(display);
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
                      size_t count = 0;
                      const CGRect *parts = any && update ? changed(update, MIRROR_DIRTY, &count) : NULL;
                      if (!parts) mirror_copy(display, whole);
                      for (size_t i = 0; parts && i < count; i++) mirror_copy(display, parts[i]);
                      if (!any) any = true, fputs("the first picture of macOS's own display is on our screen\n", stderr);
                  });
    int32_t bad = stream ? start(stream) : -1;
    fprintf(stderr, "macOS draws for a display of its own, %zu x %zu, which is copied to our screen: %d\n", w, h, bad);
}

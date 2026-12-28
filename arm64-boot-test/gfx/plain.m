#include "plain.h"
#include "probe.h"
#include "../pci/screen.h"
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurfaceRef.h>
#include <string.h>

#define SURFACES 4
static void (*to)(void *);
static const char *file;
static IOSurfaceRef ring[SURFACES];
static int turn;
static unsigned long made;
static dispatch_queue_t frames;
static dispatch_source_t each;
static struct { uint8_t *pixels; int w, h; size_t lit; } fullest;
static screen_view last;

static IOSurfaceRef surface(int w, int h) {
    for (int i = 0; i < SURFACES; i++) {
        turn = (turn + 1) % SURFACES;
        if (!ring[turn] || !IOSurfaceIsInUse(ring[turn])) break;
    }
    IOSurfaceRef s = ring[turn];
    if (s && (int)IOSurfaceGetWidth(s) == w && (int)IOSurfaceGetHeight(s) == h) return s;
    if (s) CFRelease(s);
    return ring[turn] = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4,
                                                           (id)kIOSurfaceBytesPerRow: @(IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, (size_t)w * 4)), (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
}

static void keep(const screen_view *v) {
    size_t lit = 0, line = (size_t)v->width * 4;
    uint8_t *p = malloc(line * (size_t)v->height);
    if (!p) return;
    for (int y = 0; y < v->height; y++) {
        memcpy(p + line * (size_t)y, v->pixels + (size_t)v->stride * (size_t)y, line);
        const uint32_t *row = (const uint32_t *)(p + line * (size_t)y);
        for (int x = 0; x < v->width; x++) lit += (row[x] & 0xffffff) != 0;
    }
    if (fullest.pixels && lit <= fullest.lit) return free(p);
    free(fullest.pixels);
    fullest = (typeof(fullest)){p, v->width, v->height, lit};
    printf("screen: picture %lu, %d x %d, %zu pixels aren't black\n", made, v->width, v->height, lit);
}

static void look(void) {
    screen_view v;
    if (!screen_news(&v)) return;
    IOSurfaceRef s = surface(v.width, v.height);
    if (!s) return;
    made++;
    IOSurfaceLock(s, 0, NULL);
    uint8_t *p = IOSurfaceGetBaseAddress(s);
    size_t line = IOSurfaceGetBytesPerRow(s);
    for (int y = 0; y < v.height; y++) {
        uint32_t *row = (uint32_t *)(p + line * (size_t)y);
        const uint32_t *from = (const uint32_t *)(v.pixels + (size_t)v.stride * (size_t)y);
        for (int x = 0; x < v.width; x++) row[x] = from[x] | 0xff000000;
    }
    IOSurfaceUnlock(s, 0, NULL);
    if (to) to(s);
    probe(s);
    static double next;
    double now = CFAbsoluteTimeGetCurrent();
    if (file && now > next) next = now + (to ? 0.5 : 0.05), keep(&v);
    last = v;
}

int plain_start(void (*frame)(void *), const char *picture) {
    to = frame, file = picture;
    frames = dispatch_queue_create("screen", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    each = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, frames);
    dispatch_source_set_timer(each, DISPATCH_TIME_NOW, NSEC_PER_SEC / 60, NSEC_PER_MSEC);
    dispatch_source_set_event_handler(each, ^{ look(); });
    dispatch_resume(each);
    return 0;
}

unsigned long plain_frames(void) { return made; }

void plain_finish(void) {
    dispatch_sync(frames, ^{
        dispatch_source_cancel(each);
        if (file && last.pixels) keep(&last);
        size_t w = (size_t)fullest.w, h = (size_t)fullest.h;
        printf("screen: %lu pictures, %zu of %zu pixels aren't black in the fullest\n", made, fullest.lit, w * h);
        if (!file || !fullest.pixels) return;
        NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:(NSInteger)w * 4 bitsPerPixel:32];
        const uint8_t *from = fullest.pixels;
        for (uint8_t *p = r.bitmapData, *end = p + w * h * 4; p < end; p += 4, from += 4) p[0] = from[2], p[1] = from[1], p[2] = from[0], p[3] = 255;
        [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(file) atomically:YES];
    });
}

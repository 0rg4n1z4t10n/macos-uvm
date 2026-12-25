#include "gfx.h"
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#import <ParavirtualizedGraphics/ParavirtualizedGraphics.h>
#include <dlfcn.h>

/* What the framework has on macOS 15.4 and later but its headers don't always show. The second device is private: it gives the card
 * the guest's surfaces, and Apple's own virtual machines on Apple silicon have it. */
typedef struct { uint64_t pa, len; void *at; } memory_range;
typedef void (^interrupt_block)(uint32_t);
@interface NSObject (NotInHeaders)
- (void)addRange:(memory_range)r;
- (void)setMemoryMapDescriptor:(id)m;
- (void)setUsingIOSurfaceMapper:(BOOL)yes;
- (void)setMmioLength:(size_t)n;
- (void)setRaiseInterrupt:(interrupt_block)b;
- (instancetype)initWithDescriptor:(id)d;
- (uint64_t)mmioReadAtOffset:(uint64_t)at;
- (void)mmioWriteAtOffset:(uint64_t)at value:(uint64_t)v;
@end

@protocol Mapper
- (uint64_t)mmioReadAtOffset:(uint64_t)at;
- (void)mmioWriteAtOffset:(uint64_t)at value:(uint64_t)v;
@end

static gfx_config C;
static id<PGDevice> card;
static id<PGDisplay> display;
static id<Mapper> mapper;
static id<MTLDevice> gpu;
static id<MTLCommandQueue> commands;
#define SURFACES 3
static id<MTLTexture> targets[SURFACES], target;
static int turn;
static dispatch_queue_t frames;
static CFAbsoluteTime kept_at;

static void keep_picture(void) {
    size_t w = target.width, h = target.height;
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:(NSInteger)w * 4 bitsPerPixel:32];
    [target getBytes:r.bitmapData bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    for (uint8_t *p = r.bitmapData, *end = p + w * h * 4; p < end; p += 4) { uint8_t b = p[0]; p[0] = p[2]; p[2] = b; p[3] = 255; }
    [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(C.picture) atomically:YES];
}

static void new_frame(void) {
    bool keep = C.picture && CFAbsoluteTimeGetCurrent() - kept_at > 1;
    if (!C.frame && !keep) return;
    if (keep) kept_at = CFAbsoluteTimeGetCurrent();
    id<MTLTexture> to = target = targets[turn = (turn + 1) % SURFACES];
    id<MTLCommandBuffer> b = [commands commandBuffer];
    if (![display encodeCurrentFrameToCommandBuffer:b texture:to region:MTLRegionMake2D(0, 0, to.width, to.height)]) return;
    [b addCompletedHandler:^(id<MTLCommandBuffer> done) {
        if (C.frame) C.frame(to.iosurface);
        if (keep) dispatch_async(frames, ^{ keep_picture(); });
    }];
    [b commit];
}

static void set_mode(PGDisplayCoord_t size) {
    if (target && target.width == size.x && target.height == size.y) return;
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:size.x height:size.y mipmapped:NO];
    t.usage = display.minimumTextureUsage;
    t.storageMode = MTLStorageModeShared;
    for (int i = 0; i < SURFACES; i++) {
        IOSurfaceRef s = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth: @(size.x), (id)kIOSurfaceHeight: @(size.y), (id)kIOSurfaceBytesPerElement: @4,
                                                            (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
        targets[i] = s ? [gpu newTextureWithDescriptor:t iosurface:s plane:0] : nil;
        if (s) CFRelease(s);
    }
    target = targets[0];
    printf("gfx: display %u x %u\n", size.x, size.y);
}

static int add_display(void) {
    PGDisplayDescriptor *d = [PGDisplayDescriptor new];
    d.name = @"uvm";
    d.sizeInMillimeters = NSMakeSize(C.width * 25.4 / C.per_inch, C.height * 25.4 / C.per_inch);
    d.queue = frames;
    d.modeChangeHandler = ^(PGDisplayCoord_t size, uint32_t format) { set_mode(size); };
    d.newFrameEventHandler = ^{ new_frame(); };
    display = [card newDisplayWithDescriptor:d port:0 serialNum:1];
    if (!display) return -1;
    PGDisplayCoord_t size = {(uint16_t)C.width, (uint16_t)C.height};
    set_mode(size);
    display.modeList = @[[[PGDisplayMode alloc] initWithSizeInPixels:size refreshRateInHz:60]];
    return 0;
}

static id memory_map(void) {
    id m = [NSClassFromString(@"PGMemoryMapDescriptor") new];
    [m addRange:(memory_range){C.ram_pa, C.ram_len, C.ram}];
    return m;
}

static int start_devices(void) {
    id d = [NSClassFromString(@"PGIOSurfaceHostDeviceDescriptor") new];
    [d setMmioLength:C.mapper.len];
    [d setMemoryMapDescriptor:memory_map()];
    [d setRaiseInterrupt:^(uint32_t v) { C.interrupt(C.ctx, C.mapper.irq); }];
    mapper = [[NSClassFromString(@"PGIOSurfaceHostDevice") alloc] initWithDescriptor:d];

    PGDeviceDescriptor *c = [PGDeviceDescriptor new];
    c.device = gpu;
    c.mmioLength = C.card.len;
    c.raiseInterrupt = ^(uint32_t v) { C.interrupt(C.ctx, C.card.irq); };
    [(id)c setMemoryMapDescriptor:memory_map()];
    [(id)c setUsingIOSurfaceMapper:YES];
    id<PGDevice> (*make)(PGDeviceDescriptor *) = dlsym(RTLD_DEFAULT, "PGCreateDeviceWithDescriptor");
    card = make ? make(c) : nil;
    return mapper && card ? 0 : -1;
}

int gfx_start(const gfx_config *c) {
    @autoreleasepool {
        C = *c;
        if (!NSClassFromString(@"PGMemoryMapDescriptor") || !NSClassFromString(@"PGIOSurfaceHostDevice"))
            return fprintf(stderr, "gfx: this macOS lacks the parts, 15.4 or later has them\n"), -1;
        gpu = MTLCreateSystemDefaultDevice();
        commands = [gpu newCommandQueue];
        frames = dispatch_queue_create("uvm.frames", DISPATCH_QUEUE_SERIAL);
        @try {
            if (!gpu || start_devices() || (C.width && add_display())) return fprintf(stderr, "gfx: the card can't be made\n"), -1;
        } @catch (NSException *e) {
            return fprintf(stderr, "gfx: %s\n", e.reason.UTF8String), -1;
        }
        return 0;
    }
}

bool gfx_access(uint64_t pa, unsigned size, bool write, uint64_t *value) {
    bool to_card = pa - C.card.pa < C.card.len;
    if (!C.card.len || (!to_card && pa - C.mapper.pa >= C.mapper.len)) return false;
    uint64_t at = pa - (to_card ? C.card.pa : C.mapper.pa);
    @autoreleasepool {
        if (!to_card) {
            if (write) [mapper mmioWriteAtOffset:at value:*value];
            else *value = [mapper mmioReadAtOffset:at];
        } else if (write) {
            for (unsigned o = 0; o < size; o += 4) [card mmioWriteAtOffset:at + o value:(uint32_t)(*value >> 8 * o)];
        } else {
            *value = 0;
            for (unsigned o = 0; o < size; o += 4) *value |= (uint64_t)[card mmioReadAtOffset:at + o] << 8 * o;
        }
    }
    return true;
}

unsigned long gfx_frames(void) { return display.guestPresentCount; }

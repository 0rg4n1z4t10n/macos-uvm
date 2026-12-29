#include "gfx.h"
#include "probe.h"
#include "enc.h"
#include "inside.h"
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#import <ParavirtualizedGraphics/ParavirtualizedGraphics.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <objc/runtime.h>
#include <signal.h>
#include <stdatomic.h>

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
#define SURFACES 4
static id<MTLTexture> targets[SURFACES], target;
static int turn;
static NSBitmapImageRep *pointer;
static PGDisplayCoord_t hot_spot;
static dispatch_queue_t frames;
/* "frames" in UVM_GFX: 0 fetches a picture only when the framework tells of one, 1 looks 60 times a second too, 2 also repeats the interrupts then. */
static int way = 1;
static bool newest; /* "last" in UVM_GFX: the kept picture is the last one that isn't black, not the fullest */
static double between = 0.5; /* seconds from one measured picture to the next, "measure" in UVM_GFX */
static bool waiting;
static unsigned long told, fetched, refused, ticks;
static double began;
static struct { uint8_t *pixels; size_t w, h, lit; unsigned long frame; } fullest;
static unsigned long measured;

/* Of all frames, the one with the most pixels that aren't black is kept. */
static void measure(id<MTLTexture> t) {
    size_t w = t.width, h = t.height, lit = 0;
    uint32_t *p = malloc(w * h * 4);
    [t getBytes:p bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    size_t box[4] = {w, h, 0, 0};
    for (size_t i = 0; i < w * h; i++)
        if (p[i] & 0xffffff) lit++, box[0] = MIN(box[0], i % w), box[1] = MIN(box[1], i / w), box[2] = MAX(box[2], i % w + 1), box[3] = i / w + 1;
    measured++;
    static size_t before = ~0ul;
    static int lines;
    if (lit != before && lines++ < 60)
        printf("gfx: picture %lu at %.0f ms, %zu pixels aren't black, from %zu %zu to %zu %zu; told %lu, fetched %lu, refused %lu, presents %lu\n", measured,
               (CFAbsoluteTimeGetCurrent() - began) * 1000, lit, lit ? box[0] : 0, lit ? box[1] : 0, box[2], box[3], told, fetched, refused, (unsigned long)display.guestPresentCount);
    before = lit;
    if (fullest.pixels && (newest ? !lit : lit <= fullest.lit)) return free(p);
    free(fullest.pixels);
    fullest = (typeof(fullest)){(uint8_t *)p, w, h, lit, measured};
}

/* Apple's framework runs in this process, so when the process ends early, who ended it matters. */
static atomic_bool finished;

static void where_from(const char *what) {
    void *at[48];
    dprintf(2, "\ngfx: %s, from:\n", what);
    backtrace_symbols_fd(at, backtrace(at, 48), 2);
}

static void on_exit(void) {
    if (!finished) where_from("the program ends before the card is done");
}

static void on_crash(int sig) {
    char what[40];
    signal(sig, SIG_DFL);
    snprintf(what, sizeof what, "crash with signal %d", sig);
    where_from(what);
    raise(sig);
}

void gfx_finish(void) {
    finished = true;
    if (!C.picture || !display) return;
    dispatch_sync(frames, ^{
        printf("gfx: at the end told %lu, fetched %lu, refused %lu, presents %lu, looked %lu times\n", told, fetched, refused, (unsigned long)display.guestPresentCount, ticks);
        size_t w = fullest.w, h = fullest.h;
        printf("picture: %zu of %zu pixels aren't black in the fullest frame, number %lu of %lu\n", fullest.lit, w * h, fullest.frame, measured);
        if (!fullest.pixels) return;
        NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:(NSInteger)w * 4 bitsPerPixel:32];
        const uint8_t *from = fullest.pixels;
        for (uint8_t *p = r.bitmapData, *end = p + w * h * 4; p < end; p += 4, from += 4) p[0] = from[2], p[1] = from[1], p[2] = from[0], p[3] = 255;
        [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(C.picture) atomically:YES];
    });
}

/* False when there was no picture to take. */
static bool fetch(void) {
    if (!C.frame && !C.picture) return true;
    turn = (turn + 1) % SURFACES;
    for (int i = 1; i < SURFACES && targets[turn] && IOSurfaceIsInUse(targets[turn].iosurface); i++) turn = (turn + 1) % SURFACES;
    id<MTLTexture> to = target = targets[turn];
    if (!to) return true;
    id<MTLCommandBuffer> b = [commands commandBuffer];
    if (![display encodeCurrentFrameToCommandBuffer:b texture:to region:MTLRegionMake2D(0, 0, to.width, to.height)]) return refused++, false;
    fetched++;
    [b addCompletedHandler:^(id<MTLCommandBuffer> done) {
        static bool told;
        if (done.error && !told) told = true, printf("gfx: %s\n", done.error.localizedDescription.UTF8String);
        if (C.frame) C.frame(to.iosurface);
        probe(to.iosurface);
        static _Atomic(double) next;
        double now = CFAbsoluteTimeGetCurrent();
        if (C.picture && now > atomic_load(&next)) atomic_store(&next, now + (C.frame ? between : 0.1)), dispatch_async(frames, ^{ measure(to); });
    }];
    [b commit];
    return true;
}

static void new_frame(void) {
    told++;
    waiting = !fetch();
}

static void look_again(void) {
    static unsigned long presents;
    unsigned long now = display.guestPresentCount;
    ticks++;
    if (way > 1) C.interrupt(C.ctx, C.card.irq), C.interrupt(C.ctx, C.mapper.irq);
    if (!waiting && now == presents && ticks % 15) return;
    presents = now;
    waiting = !fetch();
}

static void set_mode(PGDisplayCoord_t size) {
    if (target && target.width == size.x && target.height == size.y) return;
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:size.x height:size.y mipmapped:NO];
    t.usage = display.minimumTextureUsage;
    t.storageMode = MTLStorageModeShared;
    for (int i = 0; i < SURFACES; i++) {
        IOSurfaceRef s = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth: @(size.x), (id)kIOSurfaceHeight: @(size.y), (id)kIOSurfaceBytesPerElement: @4,
                                                            (id)kIOSurfaceBytesPerRow: @(IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, size.x * 4u)),
                                                            (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
        targets[i] = s ? [gpu newTextureWithDescriptor:t iosurface:s plane:0] : nil;
        if (!targets[i]) printf("gfx: no picture of %u x %u can be made\n", size.x, size.y);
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
    if (C.pointer) {
        d.cursorGlyphHandler = ^(NSBitmapImageRep *glyph, PGDisplayCoord_t hot) {
            printf("gfx: pointer %ld x %ld, hot spot %u %u, at %.0f ms\n", (long)glyph.pixelsWide, (long)glyph.pixelsHigh, hot.x, hot.y, (CFAbsoluteTimeGetCurrent() - began) * 1000);
            pointer = glyph, hot_spot = hot;
            C.pointer(glyph.CGImage, hot.x, hot.y);
        };
        d.cursorShowHandler = ^(BOOL shown) { C.pointer(shown ? pointer.CGImage : NULL, hot_spot.x, hot_spot.y); };
        d.cursorMoveHandler = ^{};
    }
    display = [card newDisplayWithDescriptor:d port:0 serialNum:1];
    if (!display) return -1;
    PGDisplayCoord_t size = {(uint16_t)C.width, (uint16_t)C.height};
    set_mode(size);
    display.modeList = @[[[PGDisplayMode alloc] initWithSizeInPixels:size refreshRateInHz:60]];
    if (way) {
        static dispatch_source_t clock;
        clock = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, frames);
        dispatch_source_set_timer(clock, DISPATCH_TIME_NOW, NSEC_PER_SEC / 60, NSEC_PER_MSEC);
        dispatch_source_set_event_handler(clock, ^{ look_again(); });
        dispatch_resume(clock);
    }
    return 0;
}

void gfx_resize(int width, int height) {
    if (!display) return;
    dispatch_async(frames, ^{
        PGDisplayCoord_t size = {(uint16_t)width, (uint16_t)height};
        display.modeList = @[[[PGDisplayMode alloc] initWithSizeInPixels:size refreshRateInHz:60]];
    });
}

static id memory_map(void) {
    id m = [NSClassFromString(@"PGMemoryMapDescriptor") new];
    [m addRange:(memory_range){C.ram_pa, C.ram_len, C.ram}];
    return m;
}

/* At its newest levels the framework tells the guest that a program may have more than 32 GB of graphics memory, and then refuses it to a card in our own
 * process ("Task size too large"). Its task for such a card also lacks a function whose base class ends the program. It has one that does the same with one
 * argument more, "needs to write". So the promise is taken back and the function is lent: only then do blurred materials and WebGL draw here. */
__asm__(".text\n.p2align 2\n_writable_cursor:\n    mov w4, #1\n    adrp x1, _needs_write@PAGE\n    ldr x1, [x1, _needs_write@PAGEOFF]\n    b _objc_msgSend\n");
extern void writable_cursor(void);
SEL needs_write;
static const char promise[] = "_supportsLargeUserTasks";

static bool mend_framework(void) {
    Class task = NSClassFromString(@"PGLocalTask"), device = NSClassFromString(@"_PGDevice");
    SEL lacking = NSSelectorFromString(@"writableCursorFromVirtualOffset:length:");
    needs_write = NSSelectorFromString(@"cursorFromVirtualOffsetInternal:length:needWritable:");
    if (!task || !device || !class_getInstanceVariable(device, promise)) return false;
    Method has = class_getInstanceMethod(task, needs_write), base = class_getInstanceMethod(task, lacking);
    if (!has || !base || strcmp(method_getTypeEncoding(has), "{shared_ptr<PGVirtualMemoryCursor>=^{PGVirtualMemoryCursor}^{__shared_weak_count}}36@0:8Q16Q24B32")) return false;
    class_addMethod(task, lacking, writable_cursor, method_getTypeEncoding(base));
    return true;
}

static void traced(const char *what, uint64_t at, uint64_t v) {
    static int on = -1; static _Atomic int n;
    if (on < 0) on = getenv("UVM_GFX_TRACE") ? 1 : 0;
    if (on && n++ < 1500) printf("gfxt %.2f %s %#llx %#llx\n", (CFAbsoluteTimeGetCurrent() - began) * 1000, what, at, v);
}
static void later(uint32_t v) {
    static int us = -1; static dispatch_queue_t q;
    if (us < 0) us = atoi(getenv("UVM_GFX_LATE") ?: "0"), q = dispatch_queue_create("late", 0);
    if (!us) return traced("card-irq", v, 0), C.interrupt(C.ctx, C.card.irq);
    traced("card-irq-asked", v, 0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, us * 1000), q, ^{ traced("card-irq", v, 0); C.interrupt(C.ctx, C.card.irq); });
}

typedef void (*command_way)(id, SEL, const uint16_t *, uint32_t, const void *, size_t);
static command_way swap_before, define_before;
static void dump(const char *what, const uint8_t *p, size_t n) { char t[400] = ""; for (size_t i = 0; i + 4 <= n && i < 64; i += 4) snprintf(t + strlen(t), 20, " %08x", *(const uint32_t *)(p + i)); printf("gfxt %.2f %s %zu bytes:%s\n", (CFAbsoluteTimeGetCurrent() - began) * 1000, what, n, t); }
static void swap_mapping(id self, SEL s, const uint16_t *head, uint32_t stamp, const void *p, size_t n) {
    if (getenv("UVM_GFX_TRACE")) dump("swap", p, n);
    const char *task = getenv("UVM_GFX_TASK"); uint32_t own[64];
    if (task && n <= sizeof own) memcpy(own, p, n), own[1] = (uint32_t)atoi(task), p = own;
    swap_before(self, s, head, stamp, p, n);
}
static void define_task(id self, SEL s, const uint16_t *head, uint32_t stamp, const void *p, size_t n) { if (getenv("UVM_GFX_TRACE")) dump("task", p, n); define_before(self, s, head, stamp, p, n); }

static IMP set_way(Method m, IMP i) { return ((IMP (*)(Method, IMP))dlsym(RTLD_DEFAULT, "method_setImplementation"))(m, i); }

/* Memory that a program lends to the card as "managed" has a copy in the framework, which is written back in whole pages, over what else lies in
 * them by then: the rest of the last page is often another block of the same program. So what was fetched is kept, and only the bytes that the
 * card changed since are written back. The framework asks a resource whether it copies with a compute pass of its own, as some textures do.
 * When the copy goes too, the guest may have put other pages there since the fetch, and those are written whole. UVM_GFX_PAGES=1 leaves it all as it was. */
static NSString *const merging = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void fetch(device const uint *guest [[buffer(0)]], device uint *card [[buffer(1)]], device uint *kept [[buffer(2)]], uint i [[thread_position_in_grid]]) {\n"
    "    uint v = guest[i]; card[i] = v; kept[i] = v;\n}\n"
    "kernel void whole(device uint *guest [[buffer(0)]], device const uint *card [[buffer(1)]], uint i [[thread_position_in_grid]]) { guest[i] = card[i]; }\n"
    "kernel void look(device const uint *guest [[buffer(0)]], device const uint *kept [[buffer(2)]], device atomic_uint *pages [[buffer(3)]], uint i [[thread_position_in_grid]]) {\n"
    "    uint v = guest[i], d = v ^ kept[i];\n"
    "    if (d) atomic_fetch_add_explicit(pages + i / 4096 * 2, uint((d & 0xff) != 0) + uint((d & 0xff00) != 0) + uint((d & 0xff0000) != 0) + uint((d & 0xff000000) != 0), memory_order_relaxed);\n"
    "    if (v) atomic_fetch_or_explicit(pages + i / 4096 * 2 + 1, 1, memory_order_relaxed);\n}\n"
    "kernel void give(device uint *guest [[buffer(0)]], device const uint *card [[buffer(1)]], device uint *kept [[buffer(2)]], device const uint *pages [[buffer(3)]], uint i [[thread_position_in_grid]]) {\n"
    "    uint v = card[i], d = v ^ kept[i];\n"
    "    device const uint *page = pages + i / 4096 * 2;\n"
    "    if (page[0] && (page[0] >= 8192 || !page[1])) { guest[i] = v; return; }\n"
    "    if (!d) return;\n"
    "    kept[i] = v;\n"
    "    if ((d & 0xff) && (d & 0xff00) && (d & 0xff0000) && (d & 0xff000000)) { guest[i] = v; return; }\n"
    "    device uchar *to = (device uchar *)(guest + i);\n"
    "    for (uint k = 0; k < 4; k++) if (d >> (8 * k) & 0xff) to[k] = uchar(v >> (8 * k));\n}\n";
@interface Lent : NSObject { @public __unsafe_unretained id task; uint32_t page; uint64_t length; id<MTLBuffer> kept; }
@end
@implementation Lent
@end
@protocol PagesOfTask
- (id<MTLBuffer>)newBufferForVirtualPage:(uint64_t)page length:(uint64_t)n;
- (id<MTLBuffer>)getBuffer;
- (void)setIsHostValid:(BOOL)yes;
- (void)setIsGuestValid:(BOOL)yes;
@end
@protocol Compute
- (void)setComputePipelineState:(id)p;
- (void)setBuffer:(id)b offset:(NSUInteger)o atIndex:(NSUInteger)i;
- (void)dispatchThreads:(MTLSize)n threadsPerThreadgroup:(MTLSize)g;
- (id)newLibraryWithSource:(NSString *)s options:(id)o error:(NSError **)e;
- (id)newFunctionWithName:(NSString *)n;
- (id)newComputePipelineStateWithFunction:(id)f error:(NSError **)e;
@end
typedef struct { uint64_t length; uint32_t page; } lent_facts;
typedef id (*lent_way)(__attribute__((ns_consumed)) id, SEL, id, const lent_facts *, const void *) __attribute__((ns_returns_retained));
static lent_way make_before;
static command_way discard_before;
static id fetching, looking, giving, giving_whole;
static _Thread_local bool for_good;
static const char lent_key;
enum { KEPT_AT_MOST = 16 << 20 };

__attribute__((ns_returns_retained)) static id lent_make(__attribute__((ns_consumed)) id self, SEL s, id task, const lent_facts *d, const void *placement) {
    Lent *l = [Lent new];
    l->task = task, l->page = d->page, l->length = d->length;
    id made = make_before(self, s, task, d, placement);
    if (made && fetching && l->length <= KEPT_AT_MOST) objc_setAssociatedObject(made, &lent_key, l, OBJC_ASSOCIATION_RETAIN);
    return made;
}

static void lent_pass(id<Compute> e, id pipeline, uint64_t length) {
    [e setComputePipelineState:pipeline];
    [e dispatchThreads:MTLSizeMake(length / 4, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

/* "look" counts for each page how many bytes the guest has changed since the fetch, and whether all is zero: then it has put another page there. */
static void lent_copy(id self, id<Compute> e, id pipeline, bool for_good) {
    Lent *l = objc_getAssociatedObject(self, &lent_key);
    id<MTLBuffer> guest = [(id<PagesOfTask>)l->task newBufferForVirtualPage:l->page length:l->length];
    if (!guest) return (void)printf("gfx: no pages for a buffer of %llu bytes\n", l->length);
    if (!l->kept && pipeline != giving_whole) l->kept = [gpu newBufferWithLength:l->length options:MTLStorageModePrivate << 4];
    [e setBuffer:guest offset:0 atIndex:0];
    [e setBuffer:[(id<PagesOfTask>)self getBuffer] offset:0 atIndex:1];
    [e setBuffer:l->kept offset:0 atIndex:2];
    if (pipeline == giving) [e setBuffer:[gpu newBufferWithLength:l->length / 4096 * 2 * 4 options:MTLStorageModeShared] offset:0 atIndex:3];
    if (for_good) lent_pass(e, looking, l->length);
    lent_pass(e, pipeline, l->length);
}
static BOOL lent_ours(id self, SEL s) { return objc_getAssociatedObject(self, &lent_key) != nil; }
static void lent_fetch(id self, SEL s, id e) { lent_copy(self, e, fetching, false); [(id<PagesOfTask>)self setIsHostValid:YES]; }
static void lent_give(id self, SEL s, id e) {
    Lent *l = objc_getAssociatedObject(self, &lent_key);
    lent_copy(self, e, l->kept ? giving : giving_whole, l->kept && for_good);
    [(id<PagesOfTask>)self setIsGuestValid:YES];
}
static void lent_evict(id self, SEL s, id e) { lent_copy(self, e, giving_whole, false); }
static void discarded(id self, SEL s, const uint16_t *head, uint32_t stamp, const void *p, size_t n) { for_good = true; discard_before(self, s, head, stamp, p, n); for_good = false; }

static bool only_changes(void) {
    Class c = NSClassFromString(@"PGPrivateBufferResource"), base = NSClassFromString(@"PGResource");
    SEL make = NSSelectorFromString(@"initWithTask:descriptor:placement:"), ask = NSSelectorFromString(@"needsComputePaging");
    SEL in = NSSelectorFromString(@"prepareInComputeEncoder:"), out = NSSelectorFromString(@"synchronizeInComputeEncoder:"), evict = NSSelectorFromString(@"evictInComputeEncoder:");
    Method m = class_getInstanceMethod(c, make), d = class_getInstanceMethod(NSClassFromString(@"PGFIFO"), NSSelectorFromString(@"CmdSynchronizeAndDiscardResources:stampValue:withPayload:payloadSize:"));
    if (!m || !d || strncmp(method_getTypeEncoding(m), "@40@0:8@16r^{?=QI", 17) || !class_getInstanceMethod(base, ask) || !class_getInstanceMethod(base, in) || !class_getInstanceMethod(base, out) || !class_getInstanceMethod(base, evict)
        || ![NSClassFromString(@"PGLocalTask") instancesRespondToSelector:NSSelectorFromString(@"newBufferForVirtualPage:length:")]) return false;
    NSError *error = nil;
    id<Compute> card = (id<Compute>)gpu, library = [card newLibraryWithSource:merging options:nil error:&error];
    if (!library) return printf("gfx: %s\n", error.localizedDescription.UTF8String), false;
    looking = [card newComputePipelineStateWithFunction:[library newFunctionWithName:@"look"] error:nil];
    giving = [card newComputePipelineStateWithFunction:[library newFunctionWithName:@"give"] error:nil];
    giving_whole = [card newComputePipelineStateWithFunction:[library newFunctionWithName:@"whole"] error:nil];
    fetching = [card newComputePipelineStateWithFunction:[library newFunctionWithName:@"fetch"] error:nil];
    if (!looking || !giving || !giving_whole || !fetching) return fetching = nil, false;
    class_addMethod(c, ask, (IMP)lent_ours, "B16@0:8");
    class_addMethod(c, in, (IMP)lent_fetch, "v24@0:8@16");
    class_addMethod(c, out, (IMP)lent_give, "v24@0:8@16");
    class_addMethod(c, evict, (IMP)lent_evict, "v24@0:8@16");
    make_before = (lent_way)set_way(m, (IMP)lent_make);
    discard_before = (command_way)set_way(d, (IMP)discarded);
    return true;
}

static int start_devices(void) {
    if (!getenv("UVM_GFX_PAGES") && !only_changes()) printf("gfx: this macOS's framework isn't as we know it, so managed memory is written back in whole pages\n");
    Class fifo = NSClassFromString(@"PGFIFO");
    Method m = class_getInstanceMethod(fifo, NSSelectorFromString(@"CmdDisplaySwapMapping:stampValue:withPayload:payloadSize:"));
    if (m) swap_before = (command_way)set_way(m, (IMP)swap_mapping);
    m = class_getInstanceMethod(fifo, NSSelectorFromString(@"CmdDefineTask2:stampValue:withPayload:payloadSize:"));
    if (m) define_before = (command_way)set_way(m, (IMP)define_task);
    id d = [NSClassFromString(@"PGIOSurfaceHostDeviceDescriptor") new];
    [d setMmioLength:C.mapper.len];
    [d setMemoryMapDescriptor:memory_map()];
    [d setRaiseInterrupt:^(uint32_t v) { traced("mapper-irq", v, 0); C.interrupt(C.ctx, C.mapper.irq); }];
    mapper = [[NSClassFromString(@"PGIOSurfaceHostDevice") alloc] initWithDescriptor:d];

    PGDeviceDescriptor *c = [PGDeviceDescriptor new];
    c.device = gpu;
    c.mmioLength = C.card.len;
    c.raiseInterrupt = ^(uint32_t v) { later(v); };
    [(id)c setMemoryMapDescriptor:memory_map()];
    [(id)c setUsingIOSurfaceMapper:YES];
    if ([(id)c respondsToSelector:NSSelectorFromString(@"setDeviceFeatureLevel:")]) [(id)c setValue:@0 forKey:@"deviceFeatureLevel"];
    for (NSString *one in [@(getenv("UVM_GFX") ?: "") componentsSeparatedByString:@","]) {
        NSArray<NSString *> *part = [one componentsSeparatedByString:@"="];
        if (part.count == 2 && [part[0] isEqual:@"frames"]) way = atoi(part[1].UTF8String), printf("gfx: %s\n", one.UTF8String);
        else if (part.count == 2 && [part[0] isEqual:@"measure"]) between = part[1].doubleValue;
        else if (part.count == 2 && [part[0] isEqual:@"last"]) newest = part[1].intValue;
        else if (part.count == 2) [(id)c setValue:@(part[1].longLongValue) forKey:part[0]], printf("gfx: %s\n", one.UTF8String);
    }
    bool levels = [(id)c respondsToSelector:NSSelectorFromString(@"deviceFeatureLevel")];
    bool apart = [(id)c respondsToSelector:NSSelectorFromString(@"enableProcessIsolation")] && [[(id)c valueForKey:@"enableProcessIsolation"] boolValue];
    bool newest = levels && !apart && [[(id)c valueForKey:@"deviceFeatureLevel"] intValue] != 1;
    if (newest && !mend_framework()) printf("gfx: this macOS's framework isn't as we know it, so level 1\n"), [(id)c setValue:@1 forKey:@"deviceFeatureLevel"], newest = false;
    id<PGDevice> (*make)(PGDeviceDescriptor *) = dlsym(RTLD_DEFAULT, "PGCreateDeviceWithDescriptor");
    card = make ? make(c) : nil;
    if (card && newest) [(id)card setValue:@NO forKey:@(promise)];
    return mapper && card ? 0 : -1;
}

int gfx_start(const gfx_config *c) {
    @autoreleasepool {
        C = *c;
        began = CFAbsoluteTimeGetCurrent();
        inside_start();
        atexit(on_exit);
        for (const int *s = (const int[]){SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, 0}; *s; s++) signal(*s, on_crash);
        if (!NSClassFromString(@"PGMemoryMapDescriptor") || !NSClassFromString(@"PGIOSurfaceHostDevice"))
            return fprintf(stderr, "gfx: this macOS lacks the parts, 15.4 or later has them\n"), -1;
        void (*keep_at)(NSString *) = dlsym(RTLD_DEFAULT, "MTLSetShaderCachePath");
        if (getenv("UVM_SHADERS") && keep_at) keep_at(@(getenv("UVM_SHADERS")));
        gpu = MTLCreateSystemDefaultDevice();
        commands = [gpu newCommandQueue];
        enc_watch(gpu, commands);
        frames = dispatch_queue_create("uvm.frames", getenv("UVM_THREADS") ? DISPATCH_QUEUE_SERIAL : dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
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
    traced(to_card ? write ? "card-w" : "card-r" : write ? "mapper-w" : "mapper-r", at, *value);
    return true;
}

unsigned long gfx_frames(void) { return display.guestPresentCount; }

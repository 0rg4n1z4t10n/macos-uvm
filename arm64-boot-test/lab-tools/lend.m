#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct { double red, green, blue, alpha; } Color;
@protocol Dev
- (id)newCommandQueue;
- (id)newBufferWithLength:(NSUInteger)n options:(NSUInteger)o;
- (id)newBufferWithBytesNoCopy:(void *)p length:(NSUInteger)n options:(NSUInteger)o deallocator:(void (^)(void *, NSUInteger))d;
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(NSUInteger)f;
- (NSString *)name;
- (BOOL)hasUnifiedMemory;
@end
@protocol Buf
- (id)newTextureWithDescriptor:(id)d offset:(NSUInteger)o bytesPerRow:(NSUInteger)r;
@end
@protocol Desc
+ (id)texture2DDescriptorWithPixelFormat:(NSUInteger)f width:(NSUInteger)w height:(NSUInteger)h mipmapped:(BOOL)m;
- (void)setUsage:(NSUInteger)u;
- (void)setStorageMode:(NSUInteger)m;
@end
@protocol Pass
+ (id)renderPassDescriptor;
- (id)colorAttachments;
- (id)objectAtIndexedSubscript:(NSUInteger)i;
- (void)setTexture:(id)t;
- (void)setLoadAction:(NSUInteger)a;
- (void)setStoreAction:(NSUInteger)a;
- (void)setClearColor:(Color)c;
@end
@protocol Cmd
- (id)commandBuffer;
- (id)renderCommandEncoderWithDescriptor:(id)d;
- (void)endEncoding;
- (id)blitCommandEncoder;
- (void)synchronizeResource:(id)r;
- (void)fillBuffer:(id)b range:(NSRange)r value:(uint8_t)v;
- (void)commit;
- (void)waitUntilCompleted;
- (NSUInteger)status;
- (id)error;
@end
extern id MTLCreateSystemDefaultDevice(void);

enum { AROUND = 65536 };

static size_t changed(const unsigned char *p, size_t n, unsigned char v, long *first) {
    size_t c = 0;
    for (size_t i = 0; i < n; i++)
        if (p[i] != v && !c++) *first = (long)i;
    return c;
}

static NSUInteger options;
static int syncs = 1;

static id<Cmd> paint(id<Dev> dev, id<Cmd> queue, void *p, size_t size, size_t row, int px, int format) {
    id<Buf> buf = [dev newBufferWithBytesNoCopy:p length:size options:options deallocator:nil];
    id<Desc> d = [(Class<Desc>)NSClassFromString(@"MTLTextureDescriptor") texture2DDescriptorWithPixelFormat:format width:px height:px mipmapped:NO];
    [d setUsage:5];
    [d setStorageMode:options >> 4];
    id tex = [buf newTextureWithDescriptor:d offset:0 bytesPerRow:row];
    id<Pass> pass = [(Class<Pass>)NSClassFromString(@"MTLRenderPassDescriptor") renderPassDescriptor];
    id<Pass> color = [(id<Pass>)[pass colorAttachments] objectAtIndexedSubscript:0];
    [color setTexture:tex];
    [color setLoadAction:2];
    [color setStoreAction:1];
    [color setClearColor:(Color){0.2, 0.4, 0.6, 1}];
    id<Cmd> cmd = [queue commandBuffer];
    id<Cmd> enc = [cmd renderCommandEncoderWithDescriptor:pass];
    [enc endEncoding];
    if (options && syncs) {
        id<Cmd> blit = [cmd blitCommandEncoder];
        [blit synchronizeResource:tex];
        [blit endEncoding];
    }
    [cmd commit];
    return cmd;
}

static _Atomic int stop;
struct side { volatile uint64_t *p; size_t n; uint64_t rounds, lost; long at; uint64_t is, was; };

static void *writer(void *arg) {
    struct side *s = arg;
    for (uint64_t v = 1; !stop; v++) {
        for (size_t i = 0; i < s->n; i++) s->p[i] = v;
        for (size_t i = 0; i < s->n; i++)
            if (s->p[i] != v && !s->lost++) { s->at = (long)i * 8; s->is = s->p[i]; s->was = v; }
        s->rounds = v;
    }
    return NULL;
}

static void race(id<Dev> dev, id<Cmd> queue, int seconds) {
    int sizes[] = {16, 33, 64, 100};
    for (int s = 0; s < 4; s++) {
        int px = sizes[s];
        size_t row = (px * 4 + 15) / 16 * 16, size = row * px;
        unsigned char *all;
        posix_memalign((void **)&all, 16384, size + 65536);
        memset(all, 0, size + 65536);
        unsigned char *p = all + 16384 + 1024;
        struct side a = {(void *)(p - 1024), 128}, b = {(void *)(p + size), 128};
        pthread_t ta, tb;
        stop = 0;
        pthread_create(&ta, NULL, writer, &a);
        pthread_create(&tb, NULL, writer, &b);
        int painted = 0;
        for (time_t end = time(NULL) + seconds; time(NULL) < end; painted++) @autoreleasepool { [paint(dev, queue, p, size, row, px, 80) waitUntilCompleted]; }
        stop = 1;
        pthread_join(ta, NULL);
        pthread_join(tb, NULL);
        printf("race %3d px: painted %d, before: %llu rounds, lost %llu (at %ld: %llx for %llx), behind: %llu rounds, lost %llu (at %ld: %llx for %llx)\n", px, painted, a.rounds, a.lost, a.at, a.is, a.was, b.rounds, b.lost, b.at, b.is, b.was);
        fflush(stdout);
        free(all);
    }
}

static void *traffic(void *arg) {
    unsigned seed = (unsigned)(uintptr_t)arg;
    void *held[256] = {0};
    size_t len[256] = {0};
    long bad = 0;
    while (!stop) {
        int i = rand_r(&seed) % 256;
        if (held[i]) {
            long f;
            if (changed(held[i], len[i], (unsigned char)i, &f) && !bad++) printf("heap: a block of %zu bytes changed at %ld: %02x for %02x\n", len[i], f, ((unsigned char *)held[i])[f], i);
            free(held[i]);
        }
        len[i] = 16u << (rand_r(&seed) % 12);
        held[i] = malloc(len[i]);
        memset(held[i], i, len[i]);
    }
    return (void *)bad;
}

static void heap(id<Dev> dev, id<Cmd> queue, int seconds) {
    pthread_t t[4];
    stop = 0;
    for (long i = 0; i < 4; i++) pthread_create(&t[i], NULL, traffic, (void *)(i + 1));
    long painted = 0, bad = 0, unpainted = 0;
    unsigned seed = 7;
    for (time_t end = time(NULL) + seconds; time(NULL) < end;) @autoreleasepool {
        id<Cmd> last = nil;
        void *lent[8];
        for (int k = 0; k < 8; k++, painted++) {
            int px = 16 + rand_r(&seed) % 120;
            size_t row = (px * 4 + 15) / 16 * 16;
            lent[k] = malloc(row * px);
            memset(lent[k], 0x5a, row * px);
            last = paint(dev, queue, lent[k], row * px, row, px, 80);
        }
        [last waitUntilCompleted];
        for (int k = 0; k < 8; k++) {
            unpainted += ((unsigned char *)lent[k])[3] != 0xff;
            free(lent[k]);
        }
    }
    stop = 1;
    for (int i = 0; i < 4; i++) { void *r; pthread_join(t[i], &r); bad += (long)r; }
    printf("heap: painted %ld, blocks changed %ld, unpainted %ld\n", painted, bad, unpainted);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        id<Dev> dev = MTLCreateSystemDefaultDevice();
        id<Cmd> queue = [dev newCommandQueue];
        if (argc < 2) return printf("unified memory %d\n", [dev hasUnifiedMemory]), 0;
        if (!strcmp(argv[1], "kinds")) {
            NSMutableArray *a = [NSMutableArray array];
            for (NSUInteger o = 0; o < 3; o++) [a addObject:[dev newBufferWithLength:(64 + o) << 20 options:o << 4]];
            id<Cmd> cmd = [queue commandBuffer];
            id<Cmd> blit = [cmd blitCommandEncoder];
            for (id b in a) [blit fillBuffer:b range:NSMakeRange(0, 4096) value:7];
            [blit endEncoding];
            [cmd commit];
            [cmd waitUntilCompleted];
            return printf("kinds: status %lu\n", (unsigned long)[cmd status]), 0;
        }
        if (argc > 3) options = (NSUInteger)atoi(argv[3]);
        if (argc > 4) syncs = atoi(argv[4]);
        if (argc > 2 && !strcmp(argv[1], "race")) return race(dev, queue, atoi(argv[2])), 0;
        if (argc > 2 && !strcmp(argv[1], "heap")) return heap(dev, queue, atoi(argv[2])), 0;
        int rounds = argc > 1 ? atoi(argv[1]) : 20;
        NSUInteger align = [dev minimumLinearTextureAlignmentForPixelFormat:80];
        printf("%s, rows of a multiple of %lu\n", [dev name].UTF8String, (unsigned long)align);
        int sizes[] = {16, 18, 33, 64, 100, 130, 256};
        size_t offsets[] = {0, 1024};
        struct { int format, bytes; } formats[] = {{80, 4}, {81, 4}, {70, 4}, {71, 4}, {90, 4}, {10, 1}, {25, 2}, {115, 8}, {125, 16}, {552, 8}, {554, 4}};
        for (int k = 0; k < 11; k++)
        for (int s = 0; s < 7; s++)
            for (int o = 0; o < 2; o++) {
                int format = formats[k].format, bytes = formats[k].bytes;
                align = [dev minimumLinearTextureAlignmentForPixelFormat:format];
                int px = sizes[s], before = 0, after = 0, late = 0, unpainted = 0, failed = 0;
                long at = -1, lateAt = -1;
                unsigned char what = 0, lateWhat = 0;
                size_t row = (px * bytes + align - 1) / align * align, size = row * px;
                for (int r = 0; r < rounds; r++) @autoreleasepool {
                    unsigned char *all;
                    size_t total = size + 2 * AROUND;
                    posix_memalign((void **)&all, 16384, total);
                    memset(all, 0x5a, total);
                    unsigned char *p = all + AROUND + offsets[o];
                    size_t behind = total - AROUND - offsets[o] - size;
                    @autoreleasepool {
                        id<Buf> buf = [dev newBufferWithBytesNoCopy:p length:size options:0 deallocator:nil];
                        id<Desc> d = [(Class<Desc>)NSClassFromString(@"MTLTextureDescriptor") texture2DDescriptorWithPixelFormat:format width:px height:px mipmapped:NO];
                        [d setUsage:5];
                        [d setStorageMode:0];
                        id tex = [buf newTextureWithDescriptor:d offset:0 bytesPerRow:row];
                        if (!tex) { failed++;  free(all); continue; }
                        id<Pass> pass = [(Class<Pass>)NSClassFromString(@"MTLRenderPassDescriptor") renderPassDescriptor];
                        id<Pass> color = [(id<Pass>)[pass colorAttachments] objectAtIndexedSubscript:0];
                        [color setTexture:tex];
                        [color setLoadAction:2];
                        [color setStoreAction:1];
                        [color setClearColor:(Color){0.2, 0.4, 0.6, 1}];
                        id<Cmd> cmd = [queue commandBuffer];
                        id<Cmd> enc = [cmd renderCommandEncoderWithDescriptor:pass];
                        [enc endEncoding];
                        [cmd commit];
                        [cmd waitUntilCompleted];
                        if ([cmd status] != 4) failed++;
                    }
                    if (p[0] == 0x5a && p[bytes - 1] == 0x5a) unpainted++;
                    long f = -1;
                    if (changed(all, (size_t)(p - all), 0x5a, &f)) { before++; at = f - (long)(p - all); what = all[f]; }
                    if (changed(p + size, behind, 0x5a, &f)) { after++; at = f; what = p[size + f]; }
                    memset(all, 0x33, total);
                    usleep(r % 4 ? 3000 : 60000);
                    if (changed(all, total, 0x33, &f)) { late++; lateAt = f - (long)(p - all); lateWhat = all[f]; }
                    free(all);
                }
                printf("%s format %3d, rows of %lu, %3d px, offset %4zu, %7zu bytes: %d tries, no texture %d, not painted %d, wrote before %d, behind %d (at %ld: %02x), late %d (at %ld: %02x)\n",
                       failed | unpainted | before | after | late ? "LOOK" : "good", format, (unsigned long)align, px, offsets[o], size, rounds, failed, unpainted, before, after, at, what, late, lateAt, lateWhat);
                fflush(stdout);
            }
    }
}

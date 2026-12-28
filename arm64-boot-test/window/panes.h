/* Pictures of covered windows. The guest's screen can't show what lies under another window or its shadow, so the window server draws such a window once more by itself, and the host
 * gets the strips of it that have changed. */
#include <compression.h>

@interface Pane : NSObject {
@public
    CGRect at;
    pid_t owner;
    NSArray<NSNumber *> *windows; /* front to back: its sheets, then itself */
    double due, wait;
    size_t wide, high;
    uint64_t sums[256];
    bool covered, again; /* again: covered anew, so the host shall use what it has got */
}
@end
@implementation Pane
@end

static NSMutableDictionary<NSNumber *, Pane *> *panes;
static pthread_mutex_t panes_lock = PTHREAD_MUTEX_INITIALIZER;

/* LIST is what the host gets told, front to back. SHEETS has the windows that belong to another one's picture. */
static void look_for_covered(NSString *list, NSDictionary<NSNumber *, NSArray<NSNumber *> *> *sheets) {
    CGRect front[64];
    int n = 0;
    pthread_mutex_lock(&panes_lock);
    if (!panes) panes = [NSMutableDictionary dictionary];
    NSMutableSet *there = [NSMutableSet set];
    for (NSString *l in [list componentsSeparatedByString:@"\n"]) {
        int id, pid, layer;
        CGRect r;
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf", &id, &pid, &layer, &r.origin.x, &r.origin.y, &r.size.width, &r.size.height) != 7) continue;
        bool covered = false;
        for (int i = 0; i < n; i++) covered |= CGRectIntersectsRect(with_shadow(front[i]), r);
        if (n < 64) front[n++] = r;
        if (layer) continue;
        [there addObject:@(id)];
        Pane *p = panes[@(id)] ?: (panes[@(id)] = [Pane new]);
        if (covered && !p->covered) p->due = 0, p->wait = 0.1, p->again = true;
        p->covered = covered, p->at = r, p->owner = pid;
        p->windows = [sheets[@(id)] ?: @[] arrayByAddingObject:@(id)];
    }
    for (NSNumber *id in panes.allKeys) if (![there containsObject:id]) [panes removeObjectForKey:id];
    pthread_mutex_unlock(&panes_lock);
}

/* Returns whether something was new. */
static bool send_pane(NSNumber *id, Pane *p, CGRect at, NSArray<NSNumber *> *windows) {
    static CGImageRef (*take)(CGRect, CFArrayRef, uint32_t);
    if (!take) take = dlsym(RTLD_DEFAULT, "CGWindowListCreateImageFromArray"); /* not in the headers since macOS 15 */
    const void *numbers[16];
    long n = 0;
    for (NSNumber *w in windows) if (n < 16) numbers[n++] = (const void *)(uintptr_t)(uint32_t)w.intValue;
    CFArrayRef all = CFArrayCreate(NULL, numbers, n, NULL);
    CGImageRef i = take ? take(at, all, kCGWindowImageBoundsIgnoreFraming) : NULL;
    CFRelease(all);
    if (!i) return false;
    size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i), row = w * 4, rows = row ? (1 << 20) / row : 0;
    if (rows * 256 < h) rows = (h + 255) / 256;
    uint8_t *data = w && h ? calloc(h, row) : NULL, *packed = data ? malloc(rows * row + 65536) : NULL;
    /* In the picture's own colors, which are the ones that the card gets for the screen. */
    CGContextRef c = packed ? CGBitmapContextCreate(data, w, h, 8, row, CGImageGetColorSpace(i), (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little)) : NULL;
    if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), i), CGContextRelease(c);
    CGImageRelease(i);
    NSMutableArray<NSNumber *> *new = [NSMutableArray array];
    bool all_new = p->wide != w || p->high != h;
    for (size_t y = 0, k = 0; c && y < h; y += rows, k++) {
        size_t some = h - y < rows ? h - y : rows;
        uint64_t sum = 14695981039346656037ull;
        for (size_t b = 0; b < some * row / 8; b++) sum = (sum ^ ((uint64_t *)(data + y * row))[b]) * 1099511628211ull;
        if (all_new || sum != p->sums[k]) [new addObject:@(y)];
        p->sums[k] = sum;
    }
    if (c) p->wide = w, p->high = h;
    for (NSNumber *from in new) @autoreleasepool {
        size_t y = from.unsignedIntegerValue, some = h - y < rows ? h - y : rows, size = compression_encode_buffer(packed, rows * row + 65536, data + y * row, some * row, NULL, COMPRESSION_LZ4);
        NSString *text = size ? [[NSData dataWithBytesNoCopy:packed length:size freeWhenDone:NO] base64EncodedStringWithOptions:0] : nil;
        if (text) tell([NSString stringWithFormat:@"of %d 1\npane %@ %zu %zu %zu %zu %d %@\n", p->owner, id, w, h, y, some, from == new.lastObject, text]);
    }
    if (c && !new.count && p->again) tell([NSString stringWithFormat:@"of %d 1\npane %@ %zu %zu 0 0 1 AA==\n", p->owner, id, w, h]);
    p->again = false;
    free(data), free(packed);
    return new.count;
}

/* What doesn't change is looked at less and less often, down to every 2 s. */
static void *draw_panes(void *arg) {
    for (;; usleep(20000)) @autoreleasepool {
        if (whole) continue;
        pthread_mutex_lock(&panes_lock);
        double now = CFAbsoluteTimeGetCurrent();
        NSNumber *next = nil;
        for (NSNumber *id in panes) if (panes[id]->covered && panes[id]->due <= now && (!next || panes[id]->due < panes[next]->due)) next = id;
        Pane *p = next ? panes[next] : nil;
        CGRect at = p ? p->at : CGRectMake(0, 0, 0, 0);
        NSArray *windows = p ? p->windows : nil;
        pthread_mutex_unlock(&panes_lock);
        if (!p) continue;
        bool new = send_pane(next, p, at, windows);
        double took = CFAbsoluteTimeGetCurrent() - now;
        p->wait = new ? 0.1 : fmin(p->wait * 2, 2);
        p->due = now + fmax(p->wait, took * 4);
    }
    return arg;
}

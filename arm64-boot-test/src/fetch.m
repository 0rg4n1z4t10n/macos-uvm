#import "fetch.h"
#import "../old/fetch/old.h"
#import "releases.h"
#include <CommonCrypto/CommonDigest.h>
#ifdef __arm64__
#import <Virtualization/Virtualization.h>
#endif
#include <compression.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>

static NSString *folder;

void use_folder(NSString *path) { folder = path; }

/* Apple's images of the recovery systems that Terminal, Disk Utility and the browser were seen to open in. The first is the one that the app uses unless UVM_MACOS names another. */
#define FROM_APPLE @"https://updates.cdn-apple.com/"
#define FIRST @"27.3.1" /* its files lie in the cache folder itself */
NSString *image_address(NSString *version) {
    NSDictionary *part = release_named(version ?: FIRST)[@"recovery"];
    return part[@"address"] ? [FROM_APPLE stringByAppendingString:(NSString *)part[@"address"]] : nil;
}

/* The release of macOS 11 that this is about. */
static bool with_drivers;
static NSString *old_version(void) { return getenv("UVM_MACOS") && old_known(@(getenv("UVM_MACOS"))) ? @(getenv("UVM_MACOS")) : nil; }

bool other_macos(const char *name) {
    NSDictionary *r = release_named(@(name));
    if (!r || release_unopened(r, false)) return fprintf(stderr, "error: macOS %s: %s\n", name, r ? release_unopened(r, false).UTF8String : "there is no such release in the list"), false;
    const char *version = release_name(r).UTF8String;
    if (old_known(@(version))) {
        setenv("UVM_MACOS", version, 1);
        /* The guest's own way with sandbox rules is made for 12 and later. macOS 11 has no memory disks for its own files, so its start disk has room and takes them, and they end with the VM.
         * As a disk in memory it would be called md0, and Apple's disk service (storagekitd) ends on names that are shorter than "disk0": Disk Utility then stays empty. */
        const char *secure = getenv("UVM_VMM_SECURE");
        setenv("UVM_RULES", "0", 1), setenv("ROOT", secure && !strcmp(secure, "1") ? "memory" : "disk", 0), setenv("ROOM", "512", 0);
        if (!strcmp(getenv("ROOT"), "disk")) setenv("WRITES", "/dev/null", 0);
        with_drivers = release_drivers(r);
        setenv("SCREEN", with_drivers ? "metal" : "plain", 1);
        if (!with_drivers) {
            /* There the window server draws in up to 8 pieces, and without our change to libdispatch (rules.h) it soon waits for ever for one of them if it has fewer processors. */
            if (!strcmp(getenv("UVM_VMM_SECURE") ?: "0", "1")) setenv("CPUS", "8", 0);
        }
        return true;
    }
    if (![FIRST isEqual:@(version)]) setenv("UVM_MACOS", version, 1);
    return true;
}

NSString *cache_dir(void) {
    if (folder) return folder;
    if (getenv("UVM_CACHE")) return folder = @(getenv("UVM_CACHE"));
    NSString *base = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *d = [base stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    if (getenv("UVM_MACOS")) d = [[d stringByAppendingPathComponent:@"other-macos"] stringByAppendingPathComponent:@(getenv("UVM_MACOS"))];
    if (with_drivers) d = [d stringByAppendingPathComponent:@"graphics"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

NSString *in_cache(NSString *name) { return [cache_dir() stringByAppendingPathComponent:name]; }

static NSURL *image;
static uint64_t image_size, downloaded;

void say_drivers(void) {
    NSDictionary *r = old_version() ? release_named(old_version()) : nil;
    NSString *from = release_drivers(r), *v = release_name(r);
    if (from && [from isEqual:v]) printf("graphics: macOS %1$s's Recovery draws with the Mac's graphics card. Three files that it lacks for that come from the full macOS %1$s. OLD_GRAPHICS=off or the switch in the app's window turns this off\n", v.UTF8String);
    else if (from) printf("graphics: macOS %1$s has no graphics driver for a VM and uses that of macOS %2$s, so this isn't macOS %1$s alone. OLD_GRAPHICS=off or the switch in the app's window turns this off\n", v.UTF8String, from.UTF8String);
    else if (r) printf("graphics: the VM's processors draw, without the Mac's graphics card, and nothing of another system is used%s\n", release_drivers_tried(r) ? "" : ". With the card not all apps of this release have passed our tests yet; OLD_GRAPHICS=on turns it on");
}

uint64_t fetched_bytes(void) { return downloaded; }

/* In a session of experiments the way to Apple's servers is a proxy of the app, which NSURLSession doesn't take from the environment. */
static NSURLSession *session(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *proxy = getenv("https_proxy") ? [NSURL URLWithString:@(getenv("https_proxy"))] : nil;
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        if (proxy.port) c.connectionProxyDictionary = @{@"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": proxy.port};
        s = proxy.port ? [NSURLSession sessionWithConfiguration:c] : NSURLSession.sharedSession;
    });
    return s;
}

/* UVM_DOWNLOAD_LIMIT=MB: nothing is asked for beyond that many in one run. */
static bool too_much(NSString *range) {
    static atomic_ullong asked;
    const char *limit = getenv("UVM_DOWNLOAD_LIMIT");
    uint64_t from = 0, to = 0;
    if (!range || sscanf(range.UTF8String, "bytes=%llu-%llu", &from, &to) != 2) return false;
    uint64_t all = atomic_fetch_add(&asked, to + 1 - from) + to + 1 - from;
    if (!limit || all <= strtoull(limit, NULL, 10) << 20) return false;
    fprintf(stderr, "error: the limit of %s MB for downloads is reached\n", limit);
    return true;
}

static NSData *request(NSString *method, NSString *range, NSHTTPURLResponse **resp) {
    if (resp) *resp = nil;
    if (too_much(range)) return nil;
    for (int attempt = 0; attempt < 4; attempt++) {
        NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:image];
        r.HTTPMethod = method;
        r.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        [r setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
        if (range) [r setValue:range forHTTPHeaderField:@"Range"];
        __block NSData *data;
        __block NSURLResponse *response;
        __block NSError *error;
        dispatch_semaphore_t s = dispatch_semaphore_create(0);
        [[session() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *p, NSError *e) {
            data = d; response = p; error = e;
            dispatch_semaphore_signal(s);
        }] resume];
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
        NSHTTPURLResponse *h = (NSHTTPURLResponse *)response;
        if (!error && h.statusCode >= 200 && h.statusCode < 300) {
            if (resp) *resp = h;
            return data;
        }
        fprintf(stderr, "download problem (%ld), trying again\n", (long)h.statusCode);
        sleep(2);
    }
    return nil;
}

static NSData *get(uint64_t off, uint64_t len) {
    NSMutableData *all = [NSMutableData dataWithCapacity:len];
    const uint64_t step = 32 << 20;
    for (uint64_t o = 0; o < len; o += step) {
        uint64_t n = MIN(step, len - o);
        NSHTTPURLResponse *h = nil;
        NSData *d = request(@"GET", [NSString stringWithFormat:@"bytes=%llu-%llu", off + o, off + o + n - 1], &h);
        if (h.statusCode != 206 || d.length != n) return nil;
        [all appendData:d];
        downloaded += n;
        if (len > step) { printf("progress %llu of %llu MB\n", (o + n) >> 20, len >> 20); fflush(stdout); }
    }
    return all;
}

static uint64_t le(const uint8_t *p, int n) {
    uint64_t v = 0;
    memcpy(&v, p, n);
    return v;
}

static NSMutableDictionary<NSString *, NSArray *> *entries;
/* In a whole update the parts for the start lie in a folder of their own. It has no start disk, which only a start without the recovery system needs, and the recovery system is a patch to nothing there. */
#define UPDATE @"AssetData/boot/"
#define UPDATE_BASE @"AssetData/payloadv2/basesystem_patches/arm64eBaseSystem.dmg"
static bool is_update(void) { return !entries[@"BuildManifest.plist"] && entries[UPDATE @"BuildManifest.plist"]; }

static int read_directory(void) {
    NSHTTPURLResponse *h = nil;
    if (!request(@"HEAD", nil, &h)) return -1;
    image_size = (uint64_t)h.expectedContentLength;
    if (image_size < 1 << 20) return -1;
    uint64_t tail = 128 << 10;
    NSData *end = get(image_size - tail, tail);
    const uint8_t *b = end.bytes;
    if (!b) return -1;
    int64_t e = (int64_t)tail - 22;
    while (e >= 0 && le(b + e, 4) != 0x06054b50) e--;
    if (e < 20) return -1;
    uint64_t size = le(b + e + 12, 4), off = le(b + e + 16, 4);
    if (le(b + e - 20, 4) == 0x07064b50) {
        NSData *z = get(le(b + e - 20 + 8, 8), 56);
        if (!z || le(z.bytes, 4) != 0x06064b50) return -1;
        size = le((const uint8_t *)z.bytes + 40, 8);
        off = le((const uint8_t *)z.bytes + 48, 8);
    }
    if (size > 64 << 20) return -1;
    NSData *dir = get(off, size);
    if (!dir) return -1;
    entries = [NSMutableDictionary dictionary];
    const uint8_t *p = dir.bytes, *stop = p + size;
    while (stop - p >= 46 && le(p, 4) == 0x02014b50) {
        uint64_t method = le(p + 10, 2), cs = le(p + 20, 4), us = le(p + 24, 4), lho = le(p + 42, 4);
        uint64_t nl = le(p + 28, 2), xl = le(p + 30, 2), cl = le(p + 32, 2);
        if ((uint64_t)(stop - p) < 46 + nl + xl + cl) break;
        const uint8_t *x = p + 46 + nl, *xe = x + xl;
        while (xe - x >= 4) {
            uint64_t id = le(x, 2), l = le(x + 2, 2);
            const uint8_t *v = x + 4;
            if (id == 1) {
                if (us == 0xffffffff) { us = le(v, 8); v += 8; }
                if (cs == 0xffffffff) { cs = le(v, 8); v += 8; }
                if (lho == 0xffffffff) lho = le(v, 8);
            }
            x += 4 + l;
        }
        NSString *name = [[NSString alloc] initWithBytes:p + 46 length:nl encoding:NSUTF8StringEncoding];
        if (name) entries[name] = @[@(method), @(cs), @(us), @(lho)];
        p += 46 + nl + xl + cl;
    }
    return entries.count ? 0 : -1;
}

static NSData *decompress(NSData *in, size_t size, compression_algorithm alg) {
    NSMutableData *out = [NSMutableData dataWithLength:size];
    size_t n = compression_decode_buffer(out.mutableBytes, size, in.bytes, in.length, NULL, alg);
    return n == size ? out : nil;
}

static NSData *extract(NSString *name) {
    NSArray<NSNumber *> *e = entries[name] ?: (is_update() ? entries[[UPDATE stringByAppendingString:name]] : nil);
    if (!e) return nil;
    uint64_t off = e[3].unsignedLongLongValue;
    NSData *lh = get(off, 30);
    if (!lh || le(lh.bytes, 4) != 0x04034b50) return nil;
    const uint8_t *l = lh.bytes;
    NSData *raw = get(off + 30 + le(l + 26, 2) + le(l + 28, 2), e[1].unsignedLongLongValue);
    if (!raw || e[0].intValue == 0) return raw;
    return e[0].intValue == 8 ? decompress(raw, e[2].unsignedLongLongValue, COMPRESSION_ZLIB) : nil;
}

/* The payload of one of Apple's signed parts, or the data as it is. */
static NSData *payload(NSData *d) {
    blob in = {(uint8_t *)d.bytes, d.length}, pay;
    char type[5];
    int lz;
    size_t raw;
    if (!d || im4p_payload(in, &pay, type, &lz, &raw)) return d;
    NSData *inner = [NSData dataWithBytes:pay.data length:pay.len];
    return lz ? decompress(inner, raw, COMPRESSION_LZFSE) : inner;
}

bool image_use(NSString *url) {
    image = [NSURL URLWithString:url];
    if (![image.scheme isEqual:@"https"] || ![image.host isEqual:@"updates.cdn-apple.com"]) return fprintf(stderr, "the image isn't on Apple's download server\n"), false;
    return !read_directory() || (fprintf(stderr, "couldn't read the image's table of contents\n"), false);
}
NSDictionary<NSString *, NSArray<NSNumber *> *> *image_entries(void) { return entries; }
NSData *image_bytes(uint64_t at, uint64_t n) { return get(at, n); }
NSData *image_file(NSString *name) { return name ? payload(extract(name)) : nil; }
uint64_t image_place(NSString *name) {
    NSArray<NSNumber *> *e = entries[name];
    NSData *h = e ? get(e[3].unsignedLongLongValue, 30) : nil;
    return h && le(h.bytes, 4) == 0x04034b50 ? e[3].unsignedLongLongValue + 30 + le((const uint8_t *)h.bytes + 26, 2) + le((const uint8_t *)h.bytes + 28, 2) : 0;
}

static NSURL *ask_apple(void) {
#ifndef __arm64__
    return nil;
#else
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    __block NSURL *u;
    [VZMacOSRestoreImage fetchLatestSupportedWithCompletionHandler:^(VZMacOSRestoreImage *r, NSError *e) {
        if (r) {
            u = r.URL;
            printf("image macOS %ld.%ld.%ld build %s\n", r.operatingSystemVersion.majorVersion, r.operatingSystemVersion.minorVersion,
                   r.operatingSystemVersion.patchVersion, r.buildVersion.UTF8String);
        } else {
            fprintf(stderr, "Apple's restore image lookup failed: %s\n", e.localizedDescription.UTF8String);
        }
        dispatch_semaphore_signal(s);
    }];
    if (dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC))) return nil;
    return u;
#endif
}

static int store(NSString *part, NSString *path) {
    NSData *d = extract(path);
    if (!d) {
        fprintf(stderr, "couldn't get the %s\n", part.UTF8String);
        return -1;
    }
    blob in = {(uint8_t *)d.bytes, d.length}, pay;
    char type[5];
    int lz;
    size_t raw;
    if (im4p_payload(in, &pay, type, &lz, &raw) == 0) {
        d = [NSData dataWithBytes:pay.data length:pay.len];
        if (lz) d = decompress(d, raw, COMPRESSION_LZFSE);
        if (!d) {
            fprintf(stderr, "couldn't unpack the %s\n", part.UTF8String);
            return -1;
        }
    } else {
        strcpy(type, "raw");
    }
    printf("part %s type=%s stored=%llu unpacked=%lu\n", part.UTF8String, type,
           [entries[is_update() ? [UPDATE stringByAppendingString:path] : path][1] unsignedLongLongValue], (unsigned long)d.length);
    fflush(stdout);
    NSString *f = [cache_dir() stringByAppendingPathComponent:[part stringByAppendingString:@".raw"]];
    return [d writeToFile:f atomically:YES] ? 0 : -1;
}

/* Opens the restore image and gives the parts list of its virtual machine entry. */
static NSDictionary *open_image(NSString *url_text, NSDictionary **about) {
    image = [NSURL URLWithString:url_text ?: image_address(getenv("UVM_MACOS") ? @(getenv("UVM_MACOS")) : nil)];
    if (!url_text && !get(0, 4)) {
        printf("the tested image isn't there any more, asking for the current one\n");
        image = ask_apple();
    }
    if (!image) return nil;
    if (![image.scheme isEqual:@"https"] || !([image.host isEqual:@"updates.cdn-apple.com"])) {
        fprintf(stderr, "the restore image isn't on Apple's download server\n");
        return nil;
    }
    if (read_directory()) {
        fprintf(stderr, "couldn't read the restore image's table of contents\n");
        return nil;
    }
    NSData *bm = extract(@"BuildManifest.plist");
    *about = bm ? [NSPropertyListSerialization propertyListWithData:bm options:0 format:nil error:nil] : nil;
    NSDictionary *pick;
    for (NSDictionary *id in (*about)[@"BuildIdentities"]) {
        NSDictionary *info = id[@"Info"];
        if (![info[@"DeviceClass"] isEqual:@"vma2macosap"]) continue;
        printf("identity %s / %s\n", [info[@"Variant"] description].UTF8String, [info[@"RestoreBehavior"] description].UTF8String);
        if (!pick && [info[@"RestoreBehavior"] isEqual:@"Erase"]) pick = id;
    }
    for (NSDictionary *id in (*about)[@"BuildIdentities"]) if (!pick && is_update() && [id[@"Info"][@"DeviceClass"] isEqual:@"vma2macosap"] && id[@"Manifest"][@"BaseSystem"]) pick = id;
    if (!pick) fprintf(stderr, "no virtual machine entry in the build manifest\n");
    return pick[@"Manifest"];
}

static int unpack_large(NSString *packed, NSString *to, uint64_t size) {
    blob in = map_file(packed);
    size_t room = 4 << 20;
    uint8_t *out = malloc(room);
    int fd = open(to.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    compression_stream s;
    if (!in.data || fd < 0 || compression_stream_init(&s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_OK) return -1;
    s.src_ptr = in.data, s.src_size = in.len;
    compression_status now = COMPRESSION_STATUS_OK;
    for (uint64_t made = 0; now == COMPRESSION_STATUS_OK; made += (uint64_t)(room - s.dst_size)) {
        s.dst_ptr = out, s.dst_size = room;
        now = compression_stream_process(&s, COMPRESSION_STREAM_FINALIZE);
        if (now == COMPRESSION_STATUS_ERROR || write(fd, out, room - s.dst_size) != (ssize_t)(room - s.dst_size) || (now == COMPRESSION_STATUS_END && made + room - s.dst_size != size)) now = COMPRESSION_STATUS_ERROR;
    }
    compression_stream_destroy(&s);
    free(out);
    close(fd);
    munmap(in.data, in.len);
    return now == COMPRESSION_STATUS_END ? 0 : -1;
}

/* What stays free on the Mac's disk. A download waits for room and says so, and what it has stays for the next try. */
#define KEEP_FREE (16ull << 30)
#define ROOM_WAIT 600
static bool has_room(uint64_t more) {
    struct statfs s;
    if (getenv("UVM_LAB")) return true; /* a session's own limits hold there */
    for (int waited = 0; !statfs(cache_dir().fileSystemRepresentation, &s) && (uint64_t)s.f_bavail * s.f_bsize < KEEP_FREE + more; waited += 5) {
        double lacks = (double)(KEEP_FREE + more - (uint64_t)s.f_bavail * s.f_bsize) / 1e9;
        if (waited >= ROOM_WAIT) return fprintf(stderr, "error: the disk still lacks %.1f GB with 16 GB kept free, so this stops. What is here stays, and the next start goes on from there\n", lacks), false;
        if (waited % 60 == 0) printf("waiting for room: the disk lacks %.1f GB with 16 GB kept free. This goes on by itself once they are there\n", lacks), fflush(stdout);
        sleep(5);
    }
    return true;
}

/* Copies one part to a file as it arrives. NAME.map says which pieces are there, so that a new try fetches only the rest. */
static int store_large(NSString *name, NSString *path) {
    NSArray<NSNumber *> *e = entries[path];
    NSData *lh = e ? get(e[3].unsignedLongLongValue, 30) : nil;
    if (!lh || le(lh.bytes, 4) != 0x04034b50) return -1;
    const uint8_t *l = lh.bytes;
    const uint64_t at = e[3].unsignedLongLongValue + 30 + le(l + 26, 2) + le(l + 28, 2), len = e[1].unsignedLongLongValue, step = 32 << 20, pieces = (len + step - 1) / step;
    NSString *part = in_cache([name stringByAppendingString:@".part"]), *map = in_cache([name stringByAppendingString:@".map"]), *whose = [NSString stringWithFormat:@"%@ %@ %llu\n", image.absoluteString, path, len];
    NSData *before = [NSData dataWithContentsOfFile:map], *head = [whose dataUsingEncoding:NSUTF8StringEncoding];
    bool goes_on = before.length == head.length + pieces && !memcmp(before.bytes, head.bytes, head.length) && !access(part.fileSystemRepresentation, W_OK);
    NSMutableData *there = goes_on ? [before mutableCopy] : [head mutableCopy];
    if (!goes_on) [there increaseLengthBy:pieces];
    int fd = open(part.fileSystemRepresentation, O_RDWR | O_CREAT | (goes_on ? 0 : O_TRUNC), 0644), marks = open(map.fileSystemRepresentation, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0 || marks < 0 || pwrite(marks, there.bytes, there.length, 0) != (ssize_t)there.length) return close(fd), close(marks), -1;
    const uint8_t *has = (const uint8_t *)there.bytes + head.length;
    const off_t first_mark = (off_t)head.length;
    __block atomic_int bad = 0;
    __block atomic_ullong done = 0, now = 0;
    for (uint64_t i = 0; i < pieces; i++) if (has[i]) done += MIN(step, len - i * step);
    if (done) printf("%llu of %llu MB are here from an earlier try\n", (unsigned long long)done >> 20, len >> 20);
    dispatch_semaphore_t slots = dispatch_semaphore_create(4);
    dispatch_group_t g = dispatch_group_create();
    for (uint64_t o = 0; o < len && !bad; o += step) {
        if (has[o / step]) continue;
        if (!has_room(4 * step)) { bad = 1; break; }
        dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
        dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                const uint64_t n = MIN(step, len - o);
                NSHTTPURLResponse *h = nil;
                NSData *d = request(@"GET", [NSString stringWithFormat:@"bytes=%llu-%llu", at + o, at + o + n - 1], &h);
                if (h.statusCode != 206 || d.length != n || pwrite(fd, d.bytes, n, (off_t)o) != (ssize_t)n || pwrite(marks, "\1", 1, first_mark + (off_t)(o / step)) != 1) bad = 1;
                else atomic_fetch_add(&now, n), printf("progress %llu of %llu MB\n", (atomic_fetch_add(&done, n) + n) >> 20, len >> 20);
            }
            dispatch_semaphore_signal(slots);
        });
    }
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    close(fd), close(marks);
    downloaded += now;
    if (bad) return -1;
    unlink(map.fileSystemRepresentation);
    if (e[0].intValue) {
        NSString *packed = part;
        part = in_cache([name stringByAppendingString:@".plain"]);
        if (unpack_large(packed, part, e[2].unsignedLongLongValue)) bad = fprintf(stderr, "couldn't unpack %s\n", path.UTF8String);
        unlink(packed.fileSystemRepresentation);
    }
    return bad || rename(part.fileSystemRepresentation, in_cache(name).fileSystemRepresentation) ? -1 : 0;
}

int image_save(NSString *to, NSString *name) { return store_large(to, name); }

/* Every part over 1 MB and every part of the virtual machine. */
int fetch_list(void) {
    NSDictionary *about, *man = open_image(nil, &about);
    if (!man) return -1;
    NSMutableDictionary *used = [NSMutableDictionary dictionary];
    for (NSString *k in man) if (man[k][@"Info"][@"Path"]) used[man[k][@"Info"][@"Path"]] = [NSString stringWithFormat:@"%@ %@", used[man[k][@"Info"][@"Path"]] ?: @"", k];
    for (NSString *n in [entries.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSArray<NSNumber *> *e = entries[n];
        if (e[2].unsignedLongLongValue < 1 << 20 && !used[n]) continue;
        printf("%s method=%d stored=%llu size=%llu parts=%s\n", n.UTF8String, e[0].intValue, e[1].unsignedLongLongValue,
               e[2].unsignedLongLongValue, [used[n] ?: @"" UTF8String]);
    }
    return 0;
}

int fetch_part(NSString *part, NSString *name) {
    NSDictionary *about, *man = open_image(nil, &about);
    NSString *path = man[part][@"Info"][@"Path"];
    NSData *d = path ? extract(path) : nil;
    return d && [d writeToFile:in_cache(name) atomically:YES] ? 0 : -1;
}

int fetch_large(NSString *part, NSString *name) {
    NSDictionary *about, *man = open_image(nil, &about);
    NSString *path = man[part][@"Info"][@"Path"];
    return path ? store_large(name, path) : -1;
}

/* A patch to nothing: a head of 60 bytes with the size and the hash of what comes out, then "pbzx", the size of a piece and the pieces, each packed as xz or stored. */
static int unpatch(NSString *patch, NSString *to) {
    blob in = map_file(patch);
    if (!in.data || in.len < 72 || memcmp(in.data, "BXDIFF50", 8) || le(in.data + 24, 8) || le(in.data + 32, 8) != in.len - 60 || memcmp(in.data + 60, "pbzx", 4)) return fprintf(stderr, "error: the recovery system is packed in another way\n"), -1;
    const uint64_t size = le(in.data + 16, 8);
    uint64_t each = 0, places[4096], sizes[4096];
    memcpy(&each, in.data + 64, 8), each = __builtin_bswap64(each);
    size_t n = 0;
    for (uint64_t p = 72; p + 16 <= in.len && n < 4096; p += 16 + sizes[n++]) {
        uint64_t packed;
        memcpy(&packed, in.data + p + 8, 8), sizes[n] = __builtin_bswap64(packed), places[n] = p + 16;
        if (sizes[n] > in.len - places[n]) return -1;
    }
    int fd = open(to.fileSystemRepresentation, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0 || !n || !each || each > 1 << 28) return -1;
    const uint64_t *from = places, *bytes = sizes;
    __block atomic_int bad = 0;
    dispatch_apply(n, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
        const uint8_t *b = in.data + from[i];
        const uint64_t want = i + 1 < n ? each : size - each * i;
        const bool packed = bytes[i] > 6 && !memcmp(b, "\xfd" "7zXZ", 6);
        uint8_t *out = packed ? malloc(each) : NULL;
        if (bad || (packed ? !out || compression_decode_buffer(out, each, b, bytes[i], NULL, COMPRESSION_LZMA) != want : bytes[i] != want) || pwrite(fd, packed ? out : b, want, (off_t)(each * i)) != (ssize_t)want) bad = 1;
        free(out);
    });
    CC_SHA1_CTX c;
    CC_SHA1_Init(&c);
    uint8_t *all = bad ? MAP_FAILED : mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0), hash[20];
    close(fd);
    if (all == MAP_FAILED) return munmap(in.data, in.len), fprintf(stderr, "error: the recovery system can't be unpacked\n"), -1;
    for (uint64_t o = 0; o < size; o += 1 << 24) CC_SHA1_Update(&c, all + o, (CC_LONG)MIN(1 << 24, size - o));
    CC_SHA1_Final(hash, &c);
    const bool right = !memcmp(hash, in.data + 40, 20);
    munmap(all, size), munmap(in.data, in.len);
    return right ? 0 : (fprintf(stderr, "error: the recovery system isn't what Apple's patch says\n"), -1);
}

int fetch_base(void) {
    if (old_version()) return old_fetch_base(old_version());
    if (!access(in_cache(@"base.dmg").fileSystemRepresentation, R_OK) || !access(in_cache(@"base.dmg.aea").fileSystemRepresentation, R_OK)) return 0;
    NSDictionary *about, *man = open_image(nil, &about);
    if (!man || store(@"base-trustcache", man[@"Ap,BaseSystemTrustCache"][@"Info"][@"Path"])) return -1;
    NSString *path = man[@"BaseSystem"][@"Info"][@"Path"];
    printf("part base %s\n", path.UTF8String);
    if (is_update()) {
        if (store_large(@"base.patch", UPDATE_BASE) || unpatch(@"base.patch", in_cache(@"base.dmg.new")) || rename(in_cache(@"base.dmg.new").fileSystemRepresentation, in_cache(@"base.dmg").fileSystemRepresentation)) return -1;
        return unlink(in_cache(@"base.patch").fileSystemRepresentation);
    }
    return store_large([path hasSuffix:@".aea"] ? @"base.dmg.aea" : @"base.dmg", path);
}

int fetch_safari(void) {
    if (!access(in_cache(@"safari.dmg").fileSystemRepresentation, R_OK) && (!access(in_cache(@"system.dmg").fileSystemRepresentation, R_OK) ||
                                                                             !access(in_cache(@"system.dmg.aea").fileSystemRepresentation, R_OK))) return 0;
    NSDictionary *about, *man = open_image(nil, &about);
    NSString *app = man[@"Cryptex1,AppOS"][@"Info"][@"Path"], *system = man[@"Cryptex1,SystemOS"][@"Info"][@"Path"];
    if (!app || !system || store(@"safari-trustcache", man[@"Cryptex1,AppTrustCache"][@"Info"][@"Path"]) ||
        store(@"system-trustcache", man[@"Cryptex1,SystemTrustCache"][@"Info"][@"Path"])) return -1;
    printf("parts %s, %s\n", app.UTF8String, system.UTF8String);
    if (![extract(app) writeToFile:in_cache(@"safari.dmg") atomically:YES]) return -1;
    return store_large([system hasSuffix:@".aea"] ? @"system.dmg.aea" : @"system.dmg", system);
}

int fetch_all(NSString *url_text) {
    if (!url_text && old_version()) return old_fetch(old_version());
    NSString *mark = [cache_dir() stringByAppendingPathComponent:@"complete.txt"];
    NSString *have = [NSString stringWithContentsOfFile:mark encoding:NSUTF8StringEncoding error:nil];
    if (have) {
        printf("%s", have.UTF8String);
        return 0;
    }
    NSDictionary *plist, *man = open_image(url_text, &plist);
    if (!man) return -1;
    for (NSString *k in [man.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *p = man[k][@"Info"][@"Path"];
        if (p) printf("manifest %s %llu\n", k.UTF8String, [entries[p][2] unsignedLongLongValue]);
    }
    NSString *(^path)(NSString *, NSString *) = ^(NSString *a, NSString *b) {
        return (NSString *)(man[a][@"Info"][@"Path"] ?: man[b][@"Info"][@"Path"]);
    };
    if (store(@"kernel", path(@"RestoreKernelCache", @"KernelCache")) || store(@"devicetree", path(@"RestoreDeviceTree", @"DeviceTree")) ||
        store(@"trustcache", path(@"RestoreTrustCache", @"StaticTrustCache")))
        return -1;
    if (is_update() ? ![[NSMutableData dataWithLength:1 << 20] writeToFile:in_cache(@"ramdisk.raw") atomically:YES] : store(@"ramdisk", path(@"RestoreRamDisk", @"RestoreRamDisk"))) return -1;
    NSString *note = [NSString stringWithFormat:@"image version %@ build %@, %llu MB downloaded\n", plist[@"ProductVersion"],
                      plist[@"ProductBuildVersion"], downloaded >> 20];
    printf("%s", note.UTF8String);
    return [note writeToFile:mark atomically:YES encoding:NSUTF8StringEncoding error:nil] ? 0 : -1;
}

blob map_file(NSString *name) {
    blob b = {NULL, 0};
    int fd = open((name.isAbsolutePath ? name : in_cache(name)).fileSystemRepresentation, O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st)) return b;
    void *p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (p == MAP_FAILED) return b;
    b.data = p;
    b.len = (size_t)st.st_size;
    return b;
}

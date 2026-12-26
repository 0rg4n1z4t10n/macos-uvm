#import "fetch.h"
#ifdef __arm64__
#import <Virtualization/Virtualization.h>
#endif
#include <compression.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <unistd.h>

static NSString *folder;

void use_folder(NSString *path) { folder = path; }

NSString *cache_dir(void) {
    if (folder) return folder;
    if (getenv("UVM_CACHE")) return folder = @(getenv("UVM_CACHE"));
    NSString *base = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *d = [base stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

NSString *in_cache(NSString *name) { return [cache_dir() stringByAppendingPathComponent:name]; }

static NSURL *image;
static uint64_t image_size, downloaded;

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

static NSData *request(NSString *method, NSString *range, NSHTTPURLResponse **resp) {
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
        NSHTTPURLResponse *h;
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

static int read_directory(void) {
    NSHTTPURLResponse *h;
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
    NSArray<NSNumber *> *e = entries[name];
    if (!e) return nil;
    uint64_t off = e[3].unsignedLongLongValue;
    NSData *lh = get(off, 30);
    if (!lh || le(lh.bytes, 4) != 0x04034b50) return nil;
    const uint8_t *l = lh.bytes;
    NSData *raw = get(off + 30 + le(l + 26, 2) + le(l + 28, 2), e[1].unsignedLongLongValue);
    if (!raw || e[0].intValue == 0) return raw;
    return e[0].intValue == 8 ? decompress(raw, e[2].unsignedLongLongValue, COMPRESSION_ZLIB) : nil;
}

/* macOS 27.3.1 (26C91), the version that the loader was checked with. */
static NSString *tested_image =
    @"https://updates.cdn-apple.com/2026FallFCS/b4fd2908-58c9-4027-b19b-0a631089ba22/UniversalMac_27.3.1_26C91_Restore.ipsw";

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
           [entries[path][1] unsignedLongLongValue], (unsigned long)d.length);
    fflush(stdout);
    NSString *f = [cache_dir() stringByAppendingPathComponent:[part stringByAppendingString:@".raw"]];
    return [d writeToFile:f atomically:YES] ? 0 : -1;
}

/* Opens the restore image and gives the parts list of its virtual machine entry. */
static NSDictionary *open_image(NSString *url_text, NSDictionary **about) {
    image = [NSURL URLWithString:url_text ?: tested_image];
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
    if (!pick) fprintf(stderr, "no virtual machine entry in the build manifest\n");
    return pick[@"Manifest"];
}

/* Copies one stored part to a file as it arrives. */
static int store_large(NSString *name, NSString *path) {
    NSArray<NSNumber *> *e = entries[path];
    NSData *lh = e ? get(e[3].unsignedLongLongValue, 30) : nil;
    if (!lh || le(lh.bytes, 4) != 0x04034b50) return -1;
    if (e[0].intValue) return fprintf(stderr, "%s is compressed\n", path.UTF8String), -1;
    const uint8_t *l = lh.bytes;
    const uint64_t at = e[3].unsignedLongLongValue + 30 + le(l + 26, 2) + le(l + 28, 2), len = e[1].unsignedLongLongValue, step = 32 << 20;
    NSString *part = in_cache([name stringByAppendingString:@".part"]);
    [NSFileManager.defaultManager createFileAtPath:part contents:nil attributes:nil];
    int fd = open(part.fileSystemRepresentation, O_WRONLY);
    if (fd < 0) return -1;
    __block atomic_int bad = 0;
    __block atomic_ullong done = 0;
    dispatch_semaphore_t slots = dispatch_semaphore_create(4);
    dispatch_group_t g = dispatch_group_create();
    for (uint64_t o = 0; o < len && !bad; o += step) {
        dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
        dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                const uint64_t n = MIN(step, len - o);
                NSHTTPURLResponse *h;
                NSData *d = request(@"GET", [NSString stringWithFormat:@"bytes=%llu-%llu", at + o, at + o + n - 1], &h);
                if (h.statusCode != 206 || d.length != n || pwrite(fd, d.bytes, n, (off_t)o) != (ssize_t)n) bad = 1;
                printf("progress %llu of %llu MB\n", (atomic_fetch_add(&done, n) + n) >> 20, len >> 20);
            }
            dispatch_semaphore_signal(slots);
        });
    }
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    close(fd);
    downloaded += done;
    return bad || rename(part.fileSystemRepresentation, in_cache(name).fileSystemRepresentation) ? -1 : 0;
}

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

int fetch_base(void) {
    if (!access(in_cache(@"base.dmg").fileSystemRepresentation, R_OK) || !access(in_cache(@"base.dmg.aea").fileSystemRepresentation, R_OK)) return 0;
    NSDictionary *about, *man = open_image(nil, &about);
    if (!man || store(@"base-trustcache", man[@"Ap,BaseSystemTrustCache"][@"Info"][@"Path"])) return -1;
    NSString *path = man[@"BaseSystem"][@"Info"][@"Path"];
    printf("part base %s\n", path.UTF8String);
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
        store(@"trustcache", path(@"RestoreTrustCache", @"StaticTrustCache")) || store(@"ramdisk", path(@"RestoreRamDisk", @"RestoreRamDisk")))
        return -1;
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

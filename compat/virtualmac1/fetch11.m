/* fetch-11 FOLDER [--base | --base-size]: what a start of macOS 11.3 in a VM needs, from Apple's restore image into FOLDER, under the names that uvm-boot-test looks for: the kernel for VMs joined with the drivers of
 * drivers-11.3.txt beside this program, a device tree of our own, the recovery disk and its list of trusted programs. Fetches only those parts.
 * --base fetches the recovery system as base.dmg instead, --base-size only tells how large it is. */
#import <Foundation/Foundation.h>
#include <compression.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include "join.h"
#include "loader.h"
#include "own_tree.h"
#include "udif.h"

#define URL "https://updates.cdn-apple.com/2021SpringFCS/fullrestores/071-29178/0E506A34-BA6B-40DF-AB6C-AAA981AD5953/UniversalMac_11.3_20E232_Restore.ipsw"
static NSURL *image;
static uint64_t fetched;

static NSURLSession *session(void) {
    static NSURLSession *s;
    if (s) return s;
    NSURL *proxy = getenv("https_proxy") ? [NSURL URLWithString:@(getenv("https_proxy"))] : nil;
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    if (proxy.port) c.connectionProxyDictionary = @{@"HTTPSEnable": @1, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": proxy.port};
    return s = [NSURLSession sessionWithConfiguration:c];
}

/* With N 0 only the image's length counts. */
static NSData *get(uint64_t at, uint64_t n, uint64_t *length) {
    for (int attempt = 0; attempt < 4; attempt++) {
        NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:image];
        r.HTTPMethod = n ? @"GET" : @"HEAD";
        r.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        [r setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
        if (n) [r setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", at, at + n - 1] forHTTPHeaderField:@"Range"];
        __block NSData *data;
        __block NSURLResponse *response;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [[session() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *p, NSError *e) {
            data = e ? nil : d, response = p;
            dispatch_semaphore_signal(done);
        }] resume];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        long code = ((NSHTTPURLResponse *)response).statusCode;
        if (!n && data && code == 200) return *length = (uint64_t)response.expectedContentLength, data;
        if (n && code == 206 && data.length == n) return fetched += n, data;
        fprintf(stderr, "download problem (%ld), trying again\n", code);
        sleep(2);
    }
    return nil;
}

static uint64_t le(const void *p, int n) {
    uint64_t v = 0;
    memcpy(&v, p, (size_t)n);
    return v;
}

static NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *entries; /* kept as it is or packed, its length there, its length, its place */

static bool read_contents(void) {
    uint64_t size = 0;
    if (!get(0, 0, &size) || size < 1 << 20) return false;
    NSData *end = get(size - (128 << 10), 128 << 10, NULL);
    const uint8_t *b = end.bytes;
    int64_t e = (128 << 10) - 22;
    while (b && e > 20 && le(b + e, 4) != 0x06054b50) e--;
    if (!b || e <= 20 || le(b + e - 20, 4) != 0x07064b50) return false;
    NSData *z = get(le(b + e - 12, 8), 56, NULL);
    if (!z || le(z.bytes, 4) != 0x06064b50) return false;
    uint64_t n = le((const uint8_t *)z.bytes + 40, 8);
    NSData *all = n < 64 << 20 ? get(le((const uint8_t *)z.bytes + 48, 8), n, NULL) : nil;
    entries = [NSMutableDictionary dictionary];
    for (const uint8_t *p = all.bytes, *stop = p + all.length; p && stop - p >= 46 && le(p, 4) == 0x02014b50;) {
        uint64_t v[3] = {le(p + 20, 4), le(p + 24, 4), le(p + 42, 4)}, name = le(p + 28, 2), more = le(p + 30, 2), next = 46 + name + more + le(p + 32, 2);
        if ((uint64_t)(stop - p) < next) break;
        for (const uint8_t *x = p + 46 + name, *xe = x + more; xe - x >= 4; x += 4 + le(x + 2, 2)) {
            if (le(x, 2) != 1) continue;
            const uint8_t *q = x + 4;
            for (int i = 0; i < 3; i++) {
                int k = i == 0 ? 1 : i == 1 ? 0 : 2;
                if (v[k] == 0xffffffff && q + 8 <= xe) v[k] = le(q, 8), q += 8;
            }
        }
        NSString *s = [[NSString alloc] initWithBytes:p + 46 length:name encoding:NSUTF8StringEncoding];
        if (s) entries[s] = @[@(le(p + 10, 2)), @(v[0]), @(v[1]), @(v[2])];
        p += next;
    }
    return entries.count;
}

static uint64_t place_of(NSString *name) {
    NSArray<NSNumber *> *e = entries[name];
    NSData *h = e ? get(e[3].unsignedLongLongValue, 30, NULL) : nil;
    return h && le(h.bytes, 4) == 0x04034b50 ? e[3].unsignedLongLongValue + 30 + le((const uint8_t *)h.bytes + 26, 2) + le((const uint8_t *)h.bytes + 28, 2) : 0;
}

static NSData *unpack(NSData *in, size_t size, compression_algorithm way) {
    NSMutableData *out = [NSMutableData dataWithLength:size];
    return compression_decode_buffer(out.mutableBytes, size, in.bytes, in.length, NULL, way) == size ? out : nil;
}

static NSData *whole(NSString *name) {
    uint64_t at = place_of(name);
    NSData *d = at ? get(at, entries[name][1].unsignedLongLongValue, NULL) : nil;
    if (d && entries[name][0].intValue) d = unpack(d, entries[name][2].unsignedLongLongValue, COMPRESSION_ZLIB);
    blob in = {(uint8_t *)d.bytes, d.length}, pay;
    char type[5];
    int packed;
    size_t size;
    if (!d || im4p_payload(in, &pay, type, &packed, &size)) return d;
    NSData *inner = [NSData dataWithBytes:pay.data length:pay.len];
    return packed ? unpack(inner, size, COMPRESSION_LZFSE) : inner;
}

static size_t by_lzfse(uint8_t *to, size_t size, const uint8_t *from, size_t n) { return compression_decode_buffer(to, size, from, n, NULL, COMPRESSION_LZFSE); }
static size_t by_zlib(uint8_t *to, size_t size, const uint8_t *from, size_t n) { return compression_decode_buffer(to, size, from, n, NULL, COMPRESSION_ZLIB); }
static bool from_disk(void *base, uint64_t at, void *to, size_t n) {
    @autoreleasepool {
        NSData *d = get(*(uint64_t *)base + at, n, NULL);
        if (d) memcpy(to, d.bytes, n);
        return d;
    }
}

static NSDictionary *flat(NSDictionary *info) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *end in @[@"", @"_arm64", @"_arm64e"]) {
        for (NSString *k in info) {
            bool ours = false;
            for (NSString *e in @[@"_x86_64", @"_i386", @"_arm64", @"_arm64e"]) ours = ours || [k hasSuffix:e];
            if (end.length ? [k hasSuffix:end] : !ours) out[[k substringToIndex:k.length - end.length]] = info[k];
        }
    }
    NSMutableDictionary *kinds = [NSMutableDictionary dictionary];
    for (NSString *k in out[@"IOKitPersonalities"]) {
        NSMutableDictionary *one = [out[@"IOKitPersonalities"][k] mutableCopy];
        one[@"CFBundleIdentifier"] = one[@"CFBundleIdentifier"] ?: out[@"CFBundleIdentifier"];
        one[@"IOPersonalityPublisher"] = out[@"CFBundleIdentifier"];
        kinds[k] = one;
    }
    if (kinds.count) out[@"IOKitPersonalities"] = kinds;
    return out;
}

static NSData *for_arm64e(NSData *d) {
    const uint8_t *b = d.bytes;
    if (d.length < 32) return nil;
    if (le(b, 4) != 0xbebafeca) return d;
    for (uint32_t i = 0; i < __builtin_bswap32((uint32_t)le(b + 4, 4)) && 28 + 20ull * i <= d.length; i++) {
        uint32_t v[5];
        memcpy(v, b + 8 + 20 * i, 20);
        for (int k = 0; k < 5; k++) v[k] = __builtin_bswap32(v[k]);
        if (v[0] == 0x0100000c && (v[1] & 0xff) == 2 && (uint64_t)v[2] + v[3] <= d.length) return [d subdataWithRange:NSMakeRange(v[2], v[3])];
    }
    return nil;
}

static NSData *joined(NSString *disk, NSString *list) {
    NSMutableArray *kept = [NSMutableArray array];
    NSArray<NSString *> *lines = [[NSString stringWithContentsOfFile:list encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"];
    NSData *kernel = [NSData dataWithContentsOfFile:[disk stringByAppendingPathComponent:@"kernel.release.vmapple"]];
    join_part *parts = calloc(lines.count + 1, sizeof *parts);
    int count = 1;
    parts[0] = (join_part){.id = "com.apple.kernel", .folder = "/System/Library/Kernels", .program = "kernel.release.vmapple", .exe = kernel.bytes, .exe_size = kernel.length};
    for (NSString *line in lines) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        if (w.count < 2) continue;
        NSString *at = [disk stringByAppendingPathComponent:w[1]], *base = [at stringByAppendingPathComponent:@"Contents"];
        if (access([base stringByAppendingPathComponent:@"Info.plist"].fileSystemRepresentation, R_OK)) base = at;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[base stringByAppendingPathComponent:@"Info.plist"]];
        if (![info[@"CFBundleIdentifier"] isEqual:w[0]]) return fprintf(stderr, "%s isn't %s\n", w[1].UTF8String, w[0].UTF8String), nil;
        NSString *name = info[@"OSKernelResource"] ? nil : info[@"CFBundleExecutable"], *program = [base stringByAppendingPathComponent:[@"MacOS" stringByAppendingPathComponent:name ?: @""]];
        if (name && access(program.fileSystemRepresentation, R_OK)) program = [base stringByAppendingPathComponent:name];
        NSData *exe = name ? for_arm64e([NSData dataWithContentsOfFile:program]) : nil, *about = [NSPropertyListSerialization dataWithPropertyList:flat(info) format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        NSString *folder = [@"/System/Library/Extensions" stringByAppendingPathComponent:w[1]];
        if (name && !exe) return fprintf(stderr, "%s has no program for this processor\n", w[0].UTF8String), nil;
        [kept addObjectsFromArray:@[w[0], folder, about, exe ?: @"", program]];
        parts[count++] = (join_part){.id = w[0].UTF8String, .folder = folder.UTF8String, .program = name ? [program substringFromIndex:at.length + 1].UTF8String : NULL, .exe = exe.bytes, .exe_size = exe.length,
                                     .about = about.bytes, .about_size = about.length, .loose = w.count > 2};
    }
    const uint8_t *k = kernel.bytes, *c = k + 32;
    NSData *sets;
    for (uint32_t i = kernel.length > 4096 ? (uint32_t)le(k + 16, 4) : 0; i--; c += le(c + 4, 4))
        if (le(c, 4) == 0x19 && !strncmp((const char *)c + 8, "__LINKINFO", 16)) sets = [kernel subdataWithRange:NSMakeRange(le(c + 40, 8), le(c + 48, 8))];
    NSUInteger n = sets.length;
    while (n && !((const char *)sets.bytes)[n - 1]) n--;
    id names = sets ? [NSPropertyListSerialization propertyListWithData:[sets subdataWithRange:NSMakeRange(0, n)] options:0 format:NULL error:nil] : nil;
    NSData *xml = names ? [NSPropertyListSerialization dataWithPropertyList:names format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] : nil;
    char note[2000] = "the kernel's list of names can't be read";
    size_t size = 0;
    uint8_t *made = xml ? join(parts, count, xml.bytes, xml.length, &size, note, sizeof note) : NULL;
    printf("%s: %s\n", made ? "joined" : "error", note);
    free(parts);
    return made && kept.count ? [NSData dataWithBytesNoCopy:made length:size freeWhenDone:YES] : nil;
}

/* The recovery system itself, for a base. Large, so it comes only when asked for, straight into the file, and goes on where it stopped. */
static int fetch_base(NSString *name, NSString *to, bool only_size) {
    NSString *file = [to stringByAppendingPathComponent:@"base.dmg"], *part = [file stringByAppendingString:@".part"];
    uint64_t size = [entries[name][1] unsignedLongLongValue], at = size && !entries[name][0].intValue ? place_of(name) : 0;
    if (!at) return fprintf(stderr, "the recovery system isn't in the restore image as one file\n"), 1;
    struct stat st;
    bool there = !access(file.fileSystemRepresentation, R_OK);
    printf("base.dmg: %llu MB%s\n", size / 1000000, there ? ", there already" : "");
    fflush(stdout);
    if (there || only_size) return 0;
    int fd = open(part.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0 || fstat(fd, &st) || (uint64_t)st.st_size > size) return perror("base.dmg.part"), 1;
    for (uint64_t have = (uint64_t)st.st_size; have < size;)
        @autoreleasepool {
            uint64_t n = MIN(size - have, 16ull << 20);
            NSData *d = get(at + have, n, NULL);
            if (!d || write(fd, d.bytes, n) != (ssize_t)n) return fprintf(stderr, "stopped at %llu MB; the next run goes on from there\n", have / 1000000), close(fd), 1;
            have += n;
        }
    close(fd);
    return rename(part.fileSystemRepresentation, file.fileSystemRepresentation) ? perror("base.dmg"), 1 : 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return fprintf(stderr, "usage: fetch-11 FOLDER [--base | --base-size]\n"), 64;
        NSString *to = @(argv[1]), *disk = [to stringByAppendingPathComponent:@"apple"], *list = [@(argv[0]).stringByDeletingLastPathComponent stringByAppendingPathComponent:@"drivers-11.3.txt"];
        NSFileManager *files = NSFileManager.defaultManager;
        image = [NSURL URLWithString:@URL];
        bool whole_base = argc > 2 && !strcmp(argv[2], "--base"), base_size = argc > 2 && !strcmp(argv[2], "--base-size");
        if (argc > 2 && !whole_base && !base_size) return fprintf(stderr, "unknown: %s\n", argv[2]), 64;
        [files createDirectoryAtPath:disk withIntermediateDirectories:YES attributes:nil error:nil];
        if (!read_contents()) return fprintf(stderr, "the restore image can't be read\n"), 1;
        NSData *manifest = whole(@"BuildManifest.plist");
        NSDictionary *about = manifest ? [NSPropertyListSerialization propertyListWithData:manifest options:0 format:NULL error:nil] : nil, *pick;
        for (NSDictionary *one in about[@"BuildIdentities"]) if (!pick && [one[@"Info"][@"DeviceClass"] isEqual:@"j274ap"] && [one[@"Info"][@"RestoreBehavior"] isEqual:@"Erase"]) pick = one[@"Manifest"];
        if (!pick) return fprintf(stderr, "the restore image has no parts for the first Apple silicon Mac\n"), 1;
        printf("macOS %s %s\n", [about[@"ProductVersion"] UTF8String], [about[@"ProductBuildVersion"] UTF8String]);
        if (whole_base || base_size) return fetch_base(pick[@"BaseSystem"][@"Info"][@"Path"] ?: @"", to, base_size);
        NSDictionary *want = @{@"ramdisk.raw": @"RestoreRamDisk", @"trustcache.raw": @"RestoreTrustCache"};
        for (NSString *name in want) {
            NSString *file = [to stringByAppendingPathComponent:name];
            if ([files fileExistsAtPath:file]) continue;
            NSData *d = whole(pick[want[name]][@"Info"][@"Path"] ?: @"");
            if (!d || ![d writeToFile:file atomically:YES]) return fprintf(stderr, "%s couldn't be fetched\n", name.UTF8String), 1;
            printf("%s %lu bytes\n", name.UTF8String, (unsigned long)d.length);
        }
        piece_lzfse = by_lzfse, piece_zlib = by_zlib;
        NSString *system = pick[@"OS"][@"Info"][@"Path"];
        uint64_t base = place_of(system);
        udif *u = base ? udif_open(from_disk, &base, entries[system][2].unsignedLongLongValue) : NULL;
        volume *v = u ? volume_open(udif_read, u) : NULL;
        if (!v) return fprintf(stderr, "the system in the restore image can't be read\n"), 1;
        NSMutableArray<NSString *> *folders = [NSMutableArray array];
        for (NSString *line in [[NSString stringWithContentsOfFile:list encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"])
            if ([line containsString:@" "]) {
                NSString *top = [[line componentsSeparatedByString:@" "][1] componentsSeparatedByString:@"/"].firstObject;
                if (![folders containsObject:top]) [folders addObject:top];
            }
        for (NSString *f in folders)
            if (![files fileExistsAtPath:[disk stringByAppendingPathComponent:f]] && volume_copy(v, [@"/System/Library/Extensions/" stringByAppendingString:f].UTF8String, [disk stringByAppendingPathComponent:f].fileSystemRepresentation) < 0) return 1;
        if (volume_copy(v, "/System/Library/Kernels/kernel.release.vmapple", [disk stringByAppendingPathComponent:@"kernel.release.vmapple"].fileSystemRepresentation) < 0) return 1;
        volume_close(v), udif_close(u);
        printf("fetched %llu MB\n", fetched >> 20);
        NSData *kernel = joined(disk, list);
        dt_node *tree = own_tree(16);
        NSMutableData *t = [NSMutableData dataWithLength:dt_size(tree)];
        dt_write(tree, t.mutableBytes);
        NSString *mark = [NSString stringWithFormat:@"image version %@ build %@, %llu MB downloaded\n", about[@"ProductVersion"], about[@"ProductBuildVersion"], fetched >> 20];
        if (!kernel || ![kernel writeToFile:[to stringByAppendingPathComponent:@"kernel.raw"] atomically:YES] || ![t writeToFile:[to stringByAppendingPathComponent:@"devicetree.raw"] atomically:YES]) return 1;
        return ![mark writeToFile:[to stringByAppendingPathComponent:@"complete.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

/* uvm-fetch-old FOLDER [LIST [VERSION]]: what a start of one of the releases of macOS 11 below needs, from Apple's restore image into FOLDER: its kernel for the A12Z joined with the drivers of LIST beside this program (drivers-X-11.0.txt
 * makes kernel-X.raw), the recovery disk and its list of trusted programs. Fetches only those parts. As fetch-11 of the work on VirtualMac1,1 (compat/virtualmac1). */
#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <compression.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include "join.h"
#include "loader.h"
#include "udif.h"

static NSString *const IMAGES[][2] = {
    {@"11.0.1", @"https://updates.cdn-apple.com/2020FallFCS/fullrestores/001-79706/93A4C43C-2B45-47AF-84EA-794F8886B85C/UniversalMac_11.0.1_20B29_Restore.ipsw"},
    {@"11.1", @"https://updates.cdn-apple.com/2020FallFCS/fullrestores/001-86608/A64021D1-CE56-4ABE-BB05-566A951EE3D0/UniversalMac_11.1_20C69_Restore.ipsw"},
    {@"11.2.3", @"https://updates.cdn-apple.com/2021WinterFCS/fullrestores/071-14756/5676903C-6D55-4412-B9DF-969F15F5491A/UniversalMac_11.2.3_20D91_Restore.ipsw"},
    {@"11.3", @"https://updates.cdn-apple.com/2021SpringFCS/fullrestores/071-29178/0E506A34-BA6B-40DF-AB6C-AAA981AD5953/UniversalMac_11.3_20E232_Restore.ipsw"},
    {@"11.3.1", @"https://updates.cdn-apple.com/2021SpringFCS/fullrestores/071-32411/2A29A9DC-01C7-4A50-A6C4-9705269F780D/UniversalMac_11.3.1_20E241_Restore.ipsw"},
    {@"11.4", @"https://updates.cdn-apple.com/2021SpringFCS/fullrestores/071-00710/AB478B0E-D78C-4DFE-9BDA-5497969A5272/UniversalMac_11.4_20F71_Restore.ipsw"},
    {@"11.5.2", @"https://updates.cdn-apple.com/2021SummerFCS/fullrestores/071-78715/CFEE4AA0-C104-479B-BDE1-3BFA1DFE710C/UniversalMac_11.5.2_20G95_Restore.ipsw"},
    {@"11.6", @"https://updates.cdn-apple.com/2021FallFCS/fullrestores/071-97388/C361BF5E-0E01-47E5-8D30-5990BC3C9E29/UniversalMac_11.6_20G165_Restore.ipsw"},
    {@"11.7.11", @"https://updates.cdn-apple.com/2023SpringFCS/patches/047-32255/8C537538-2276-4D30-AEA3-8934521EA560/com_apple_MobileAsset_MacSoftwareUpdate/e7e703b5528a1d73fbcdb37c487160f9e4af5948.zip"},
};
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

/* A file of the image by its path beside BuildManifest.plist, or by its name alone where that path leads elsewhere. */
static NSData *beside(NSString *path) {
    if (entries[path]) return whole(path);
    for (NSString *n in entries) if ([n.lastPathComponent isEqual:path.lastPathComponent]) return whole(n);
    return nil;
}

/* 11.7.11 comes only as a whole update of 11.5 GB. Its files lie one after another in archives, packed in pieces that can be read alone. PLAN (made on Linux by compat/arm64/pieces11.py) says which pieces to read,
 * and where each file lies in them. Each file is compared with its hash there before it gets its name. Drivers lie in FOLDER without the folders above them, unless FULL is set. */
static bool from_update(NSString *plan, NSString *folder, bool full) {
    NSMutableArray<NSArray<NSString *> *> *pieces = [NSMutableArray array], *files = [NSMutableArray array];
    for (NSString *line in [[NSString stringWithContentsOfFile:plan encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        if (w.count == 6 && [w[0] isEqual:@"piece"] && pieces.count == (NSUInteger)w[1].integerValue) [pieces addObject:w];
        if (w.count == 6 && [w[0] isEqual:@"file"]) [files addObject:w];
    }
    typedef struct { int fd; NSUInteger first, at; uint64_t left; CC_SHA256_CTX hash; } part;
    part *parts = calloc(files.count + 1, sizeof *parts);
    NSMutableArray<NSString *> *to = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *places = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < files.count; i++) {
        NSString *path = full ? files[i][1] : [files[i][1] hasPrefix:@"System/Library/Extensions/"] ? [files[i][1] substringFromIndex:26] : files[i][1].lastPathComponent;
        if ([path containsString:@".."] || [path hasPrefix:@"/"]) return fprintf(stderr, "a path of the plan leads elsewhere\n"), false;
        [to addObject:[folder stringByAppendingPathComponent:path]];
        parts[i] = (part){-1, (NSUInteger)files[i][2].integerValue, (NSUInteger)files[i][3].integerValue, (uint64_t)files[i][4].longLongValue, {}};
        CC_SHA256_Init(&parts[i].hash);
        [NSFileManager.defaultManager createDirectoryAtPath:to[i].stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    }
    int written = 0;
    for (NSUInteger n = 0; n < pieces.count; n++) @autoreleasepool {
        NSArray<NSString *> *w = pieces[n];
        NSString *name = [@"AssetData/payloadv2" stringByAppendingPathComponent:w[2]];
        if (!places[name]) places[name] = @(place_of(name));
        uint64_t from = places[name].unsignedLongLongValue, size = (uint64_t)w[5].longLongValue;
        NSData *d = from ? get(from + (uint64_t)w[3].longLongValue, (uint64_t)w[4].longLongValue, NULL) : nil;
        if (d && d.length != size) d = unpack(d, size, COMPRESSION_LZMA);
        if (!d) return fprintf(stderr, "a piece of %s can't be read\n", w[2].UTF8String), false;
        for (NSUInteger i = 0; i < files.count; i++) {
            part *p = &parts[i];
            if (n < p->first || (n > p->first && !p->left) || (n == p->first && p->at > d.length)) continue;
            NSString *half = [to[i] stringByAppendingString:@".part"];
            if (n == p->first) p->fd = open(half.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            NSUInteger start = n == p->first ? p->at : 0, some = (NSUInteger)MIN(p->left, d.length - start);
            const uint8_t *b = (const uint8_t *)d.bytes + start;
            CC_SHA256_Update(&p->hash, b, (CC_LONG)some);
            if (p->fd < 0 || write(p->fd, b, some) != (ssize_t)some) return fprintf(stderr, "%s can't be written\n", to[i].lastPathComponent.UTF8String), false;
            if (p->left -= some) continue;
            close(p->fd);
            uint8_t hash[CC_SHA256_DIGEST_LENGTH];
            CC_SHA256_Final(hash, &p->hash);
            NSMutableString *hex = [NSMutableString string];
            for (int k = 0; k < CC_SHA256_DIGEST_LENGTH; k++) [hex appendFormat:@"%02x", hash[k]];
            if (![hex isEqual:files[i][5]]) return fprintf(stderr, "%s isn't what the plan says\n", to[i].lastPathComponent.UTF8String), false;
            if (rename(half.fileSystemRepresentation, to[i].fileSystemRepresentation)) return fprintf(stderr, "%s can't be written\n", to[i].lastPathComponent.UTF8String), false;
            written++;
        }
    }
    free(parts);
    printf("%d files out of %lu pieces\n", written, (unsigned long)pieces.count);
    return written && written == (int)files.count;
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
    if (le(b, 4) != 0xbebafeca) return le(b + 4, 4) == 0x0100000c ? d : nil;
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
    NSData *kernel = [NSData dataWithContentsOfFile:[disk stringByAppendingPathComponent:@"kernel.release.t8020"]];
    join_part *parts = calloc(lines.count + 1, sizeof *parts);
    NSMutableSet *gone = [NSMutableSet set], *excused = [NSMutableSet set];
    int count;
    bool again;
    for (NSString *line in lines) if ([line hasPrefix:@"- "]) [excused addObject:[line substringFromIndex:2]];
round:
    again = false, count = 1;
    parts[0] = (join_part){.id = "com.apple.kernel", .folder = "/System/Library/Kernels", .program = "kernel.release.t8020", .exe = kernel.bytes, .exe_size = kernel.length};
    for (NSString *line in lines) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        if (w.count < 2 || [w[0] isEqual:@"-"]) continue;
        NSString *at = [disk stringByAppendingPathComponent:w[1]], *base = [at stringByAppendingPathComponent:@"Contents"];
        if (access([base stringByAppendingPathComponent:@"Info.plist"].fileSystemRepresentation, R_OK)) base = at;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[base stringByAppendingPathComponent:@"Info.plist"]];
        if (!info) {
            if (![gone containsObject:w[0]]) printf("not in this release: %s\n", w[0].UTF8String), [gone addObject:w[0]];
            continue;
        }
        if (![info[@"CFBundleIdentifier"] isEqual:w[0]]) return fprintf(stderr, "%s isn't %s\n", w[1].UTF8String, w[0].UTF8String), nil;
        NSString *name = info[@"OSKernelResource"] ? nil : info[@"CFBundleExecutable"], *program = [base stringByAppendingPathComponent:[@"MacOS" stringByAppendingPathComponent:name ?: @""]];
        if (name && access(program.fileSystemRepresentation, R_OK)) program = [base stringByAppendingPathComponent:name];
        NSData *exe = name ? for_arm64e([NSData dataWithContentsOfFile:program]) : nil, *about = [NSPropertyListSerialization dataWithPropertyList:flat(info) format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        NSString *folder = [@"/System/Library/Extensions" stringByAppendingPathComponent:w[1]];
        bool lacks = name && !exe;
        if (lacks && [excused containsObject:w[0]]) {
            NSMutableDictionary *empty = [flat(info) mutableCopy];
            [empty removeObjectForKey:@"CFBundleExecutable"], [empty removeObjectForKey:@"IOKitPersonalities"];
            about = [NSPropertyListSerialization dataWithPropertyList:empty format:NSPropertyListXMLFormat_v1_0 options:0 error:nil], name = nil, lacks = false;
        }
        for (NSString *need in info[@"OSBundleLibraries"]) lacks |= [gone containsObject:need];
        if (lacks) {
            if (![gone containsObject:w[0]]) again = true, [gone addObject:w[0]];
            printf("left out: %s\n", w[0].UTF8String);
            continue;
        }
        [kept addObjectsFromArray:@[w[0], folder, about, exe ?: @"", program]];
        parts[count++] = (join_part){.id = w[0].UTF8String, .folder = folder.UTF8String, .program = name ? [program substringFromIndex:at.length + 1].UTF8String : NULL, .exe = exe.bytes, .exe_size = exe.length,
                                     .about = about.bytes, .about_size = about.length, .loose = w.count > 2};
    }
    if (again) goto round;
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

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return fprintf(stderr, "usage: uvm-fetch-old FOLDER plan FILE (parts of 11.7.11), FOLDER take VERSION PATH... (files of the full system), or FOLDER [LIST [VERSION]], VERSION one of 11.0.1 (as without it), 11.1, 11.2.3, 11.4, 11.5.2, 11.6, 11.7.11\n"), 64;
        if (argc == 4 && !strcmp(argv[2], "plan")) {
            for (size_t i = 0; i < sizeof IMAGES / sizeof *IMAGES; i++) if ([IMAGES[i][0] isEqual:@"11.7.11"]) image = [NSURL URLWithString:IMAGES[i][1]];
            bool all = image && read_contents() && from_update(@(argv[3]), @(argv[1]), true);
            return printf("downloaded %llu MB\n", fetched >> 20), !all;
        }
        NSString *to = @(argv[1]), *disk = [to stringByAppendingPathComponent:@"apple"], *list = [@(argv[0]).stringByDeletingLastPathComponent stringByAppendingPathComponent:argc > 2 ? @(argv[2]) : @"drivers-11.0.txt"];
        NSFileManager *files = NSFileManager.defaultManager;
        NSString *version = argc > 3 ? @(argv[3]) : @"11.0.1";
        for (size_t i = 0; i < sizeof IMAGES / sizeof *IMAGES; i++) if ([version isEqual:IMAGES[i][0]]) image = [NSURL URLWithString:IMAGES[i][1]];
        if (!image) return fprintf(stderr, "no restore image is known for %s\n", version.UTF8String), 64;
        if (![image.scheme isEqual:@"https"] || ![image.host isEqual:@"updates.cdn-apple.com"]) return fprintf(stderr, "the restore image isn't on Apple's download server\n"), 1;
        bool take = argc > 4 && !strcmp(argv[2], "take");
        [files createDirectoryAtPath:take ? to : disk withIntermediateDirectories:YES attributes:nil error:nil];
        if (!read_contents()) return fprintf(stderr, "the restore image can't be read\n"), 1;
        bool update = [version isEqual:@"11.7.11"];
        NSData *manifest = update ? whole(@"AssetData/boot/BuildManifest.plist") : whole(@"BuildManifest.plist");
        NSDictionary *about = manifest ? [NSPropertyListSerialization propertyListWithData:manifest options:0 format:NULL error:nil] : nil, *pick;
        for (NSDictionary *one in about[@"BuildIdentities"]) if (!pick && [one[@"Info"][@"DeviceClass"] isEqual:@"j274ap"] && (update || [one[@"Info"][@"RestoreBehavior"] isEqual:@"Erase"])) pick = one[@"Manifest"];
        if (!pick) return fprintf(stderr, "the restore image has no parts for the first Apple silicon Mac\n"), 1;
        printf("macOS %s %s\n", [about[@"ProductVersion"] UTF8String], [about[@"ProductBuildVersion"] UTF8String]);
        if (take) {
            piece_lzfse = by_lzfse, piece_zlib = by_zlib;
            NSString *system = pick[@"OS"][@"Info"][@"Path"];
            uint64_t base = place_of(system);
            udif *u = base ? udif_open(from_disk, &base, entries[system][2].unsignedLongLongValue) : NULL;
            volume *v = u ? volume_open(udif_read, u) : NULL;
            if (!v) return fprintf(stderr, "the system in the restore image can't be read\n"), 1;
            for (int i = 4; i < argc; i++) {
                NSString *out = [to stringByAppendingPathComponent:@(argv[i])];
                [files createDirectoryAtPath:out.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                if (![files fileExistsAtPath:out] && volume_copy(v, argv[i], out.fileSystemRepresentation) < 0) return fprintf(stderr, "%s couldn't be taken\n", argv[i]), 1;
                printf("%s, %llu MB fetched so far\n", argv[i], fetched >> 20);
            }
            return 0;
        }
        NSDictionary *want = @{@"ramdisk.raw": @"RestoreRamDisk", @"trustcache.raw": @"RestoreTrustCache"};
        for (NSString *name in want) {
            NSString *file = [to stringByAppendingPathComponent:name];
            if ([files fileExistsAtPath:file]) continue;
            NSData *d = beside(pick[want[name]][@"Info"][@"Path"] ?: @"");
            if (!d || ![d writeToFile:file atomically:YES]) return fprintf(stderr, "%s couldn't be fetched\n", name.UTF8String), 1;
            printf("%s %lu bytes\n", name.UTF8String, (unsigned long)d.length);
        }
        if (update) {
            if (!from_update([list.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"pieces-11.7.11.txt"], disk, false)) return 1;
        } else {
            piece_lzfse = by_lzfse, piece_zlib = by_zlib;
            NSString *system = pick[@"OS"][@"Info"][@"Path"];
            uint64_t base = place_of(system);
            udif *u = base ? udif_open(from_disk, &base, entries[system][2].unsignedLongLongValue) : NULL;
            volume *v = u ? volume_open(udif_read, u) : NULL;
            if (!v) return fprintf(stderr, "the system in the restore image can't be read\n"), 1;
            NSMutableArray<NSString *> *folders = [NSMutableArray array];
            for (NSString *line in [[NSString stringWithContentsOfFile:list encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"])
                if ([line containsString:@" "]) {
                    if ([line hasPrefix:@"- "]) continue;
                    NSString *top = [[line componentsSeparatedByString:@" "][1] componentsSeparatedByString:@"/"].firstObject;
                    if (![folders containsObject:top]) [folders addObject:top];
                }
            for (NSString *f in folders)
                if (![files fileExistsAtPath:[disk stringByAppendingPathComponent:f]] && volume_copy(v, [@"/System/Library/Extensions/" stringByAppendingString:f].UTF8String, [disk stringByAppendingPathComponent:f].fileSystemRepresentation) < 0) return 1;
            if (volume_copy(v, "/System/Library/Kernels/kernel.release.t8020", [disk stringByAppendingPathComponent:@"kernel.release.t8020"].fileSystemRepresentation) < 0) return 1;
            volume_close(v), udif_close(u);
        }
        printf("fetched %llu MB\n", fetched >> 20);
        NSData *kernel = joined(disk, list);
        NSString *name = [[list.lastPathComponent stringByReplacingOccurrencesOfString:@"drivers" withString:@"kernel"] stringByReplacingOccurrencesOfString:@"-11.0.txt" withString:@".raw"];
        NSString *mark = [NSString stringWithFormat:@"image version %@ build %@, %llu MB downloaded\n", about[@"ProductVersion"], about[@"ProductBuildVersion"], fetched >> 20];
        if (!kernel || ![kernel writeToFile:[to stringByAppendingPathComponent:name] atomically:YES]) return 1;
        return ![mark writeToFile:[to stringByAppendingPathComponent:@"complete.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

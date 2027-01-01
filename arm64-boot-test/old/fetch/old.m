/* What a start of macOS 11 needs, which Apple's restore images don't have ready-made for a VM: a kernel of that release, joined on this Mac with drivers of the same release. Only those parts are fetched. */
#import "../../src/fetch.h"
#import "../../src/releases.h"
#include <CommonCrypto/CommonDigest.h>
#include <compression.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../card.h"
#include "../own_tree.h"
#include "join.h"
#include "old.h"
#include "udif.h"

/* 11.0 to 11.2 and 11.4 to 11.7 have no kernel for VMs that Apple would have put in, so theirs is the one of the developers' Mac with an A12Z. 11.3 has one. 11.7.11 is only there as a whole update. */
typedef struct { __strong NSString *version, *kernel, *drivers, *pieces, *image; } old_release;
static NSArray<NSString *> *list_of(NSString *name);

static const old_release *release_of(NSString *version) {
    static old_release found[2];
    static int turn;
    NSDictionary *d = release_named(version);
    if (![release_major(d) isEqual:@"11"] || release_is_intel(d)) return NULL;
    for (int i = 0; i < 2; i++) if ([found[i].version isEqual:version]) return &found[i];
    const int minor = [(NSString *)d[@"version"] componentsSeparatedByString:@"."][1].intValue;
    NSString *plan = [d[@"recovery"][@"from"] isEqual:@"update"] ? [NSString stringWithFormat:@"pieces-%@.txt", version] : nil;
    if (plan && !list_of(plan)) return NULL;
    old_release *r = &found[turn++ % 2];
    r->version = version, r->image = d[@"recovery"][@"address"], r->pieces = plan;
    r->kernel = minor == 3 ? @"kernel.release.vmapple" : @"kernel.release.t8020";
    r->drivers = minor < 3 ? @"drivers-keys-11.0.txt" : minor == 3 ? @"drivers-11.3.txt" : @"drivers-late-11.0.txt";
    return r;
}
bool old_known(NSString *version) { return release_of(version); }

static const struct { const char *name, *text; } LISTS[] = {
#include "old-lists.inc"
};
static NSArray<NSString *> *list_of(NSString *name) {
    for (size_t i = 0; i < sizeof LISTS / sizeof *LISTS; i++) if ([name isEqual:@(LISTS[i].name)]) return [@(LISTS[i].text) componentsSeparatedByString:@"\n"];
    return nil;
}

static uint64_t le(const void *p, int n) {
    uint64_t v = 0;
    memcpy(&v, p, (size_t)n);
    return v;
}
static NSData *unpack(NSData *in, size_t size, compression_algorithm way) {
    NSMutableData *out = [NSMutableData dataWithLength:size];
    return compression_decode_buffer(out.mutableBytes, size, in.bytes, in.length, NULL, way) == size ? out : nil;
}

/* 11.7.11 comes only as a whole update of 11.5 GB. Its files lie one after another in archives, packed in pieces that can be read alone. PLAN (made on Linux by compat/arm64/pieces11.py) says which pieces to read,
 * and where each file lies in them. Each file is compared with its hash there before it gets its name. Drivers lie in FOLDER without the folders above them, unless FULL is set.
 * Of a library cache the plan has only the pieces that are needed, and the rest of FOLDER/library-cache stays empty. */
static bool from_update(NSString *plan, NSString *folder, bool full) {
    NSMutableArray<NSArray<NSString *> *> *pieces = [NSMutableArray array], *files = [NSMutableArray array], *some_parts = [NSMutableArray array];
    int cache = -1;
    for (NSString *line in list_of(plan)) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        if (w.count == 6 && [w[0] isEqual:@"piece"] && pieces.count == (NSUInteger)w[1].integerValue) [pieces addObject:w];
        if (w.count == 6 && [w[0] isEqual:@"file"]) [files addObject:w];
        if (w.count == 5 && [w[0] isEqual:@"part"]) [some_parts addObject:w];
        if (w.count == 2 && [w[0] isEqual:@"cache"] && (cache = open([folder stringByAppendingPathComponent:@"library-cache"].fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644)) >= 0) ftruncate(cache, w[1].longLongValue);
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
        if (!places[name]) places[name] = @(image_place(name));
        uint64_t from = places[name].unsignedLongLongValue, size = (uint64_t)w[5].longLongValue;
        NSData *d = from ? image_bytes(from + (uint64_t)w[3].longLongValue, (uint64_t)w[4].longLongValue) : nil;
        if (d && d.length != size) d = unpack(d, size, COMPRESSION_LZMA);
        if (!d) return fprintf(stderr, "a piece of %s can't be read\n", w[2].UTF8String), false;
        for (NSArray<NSString *> *p in some_parts) {
            const uint64_t at = (uint64_t)p[2].longLongValue, n_part = (uint64_t)p[4].longLongValue;
            if ((NSUInteger)p[1].integerValue == n && (at > size || n_part > size - at || pwrite(cache, (const uint8_t *)d.bytes + at, n_part, p[3].longLongValue) != (ssize_t)n_part)) return fprintf(stderr, "a part of the library cache can't be written\n"), false;
        }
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
    if (cache >= 0) close(cache);
    printf("%d files out of %lu pieces\n", written, (unsigned long)pieces.count);
    return written && written == (int)files.count;
}

static size_t by_lzfse(uint8_t *to, size_t size, const uint8_t *from, size_t n) { return compression_decode_buffer(to, size, from, n, NULL, COMPRESSION_LZFSE); }
static size_t by_zlib(uint8_t *to, size_t size, const uint8_t *from, size_t n) { return compression_decode_buffer(to, size, from, n, NULL, COMPRESSION_ZLIB); }
static bool from_disk(void *base, uint64_t at, void *to, size_t n) {
    @autoreleasepool {
        NSData *d = image_bytes(*(uint64_t *)base + at, n);
        if (d) memcpy(to, d.bytes, n);
        return d;
    }
}

static NSString *const LENT = @"drivers-lent.txt";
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

/* The drivers of drivers-lent.txt, from the folder LENT, join the kernel in place of the release's own of the same name. */
static NSData *joined(NSString *disk, NSString *list, NSString *kernel_name, NSString *lent) {
    NSMutableArray *kept = [NSMutableArray array];
    NSArray<NSString *> *others = lent ? list_of(LENT) : nil;
    NSMutableArray<NSString *> *lines = [(others ?: @[]) mutableCopy];
    for (NSString *line in list_of(list)) {
        bool ours = true;
        for (NSString *other in others) ours = ours && (!other.length || ![[line componentsSeparatedByString:@" "][0] isEqual:[other componentsSeparatedByString:@" "][0]]);
        if (ours) [lines addObject:line];
    }
    NSData *kernel = [NSData dataWithContentsOfFile:[disk stringByAppendingPathComponent:kernel_name]];
    join_part *parts = calloc(lines.count + 1, sizeof *parts);
    /* A driver for Intel only takes along all that name it as something they need. A line "- NAME" says that nobody uses anything of it here. */
    NSMutableSet *gone = [NSMutableSet set], *excused = [NSMutableSet set];
    for (NSString *line in lines) if ([line hasPrefix:@"- "]) [excused addObject:[line substringFromIndex:2]];
    int count;
    bool again;
round:
    again = false, count = 1;
    parts[0] = (join_part){.id = "com.apple.kernel", .folder = "/System/Library/Kernels", .program = kernel_name.UTF8String, .exe = kernel.bytes, .exe_size = kernel.length};
    for (NSString *line in lines) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        if (w.count < 2 || [w[0] isEqual:@"-"]) continue;
        NSString *at = [[others containsObject:line] ? lent : disk stringByAppendingPathComponent:w[1]], *base = [at stringByAppendingPathComponent:@"Contents"];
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
        if ([others containsObject:line]) printf("lent: %s %s\n", w[0].UTF8String, [info[@"CFBundleVersion"] UTF8String]);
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


static NSDictionary *manifest_of(const old_release *r, NSDictionary **about) {
    if (!image_use([@"https://updates.cdn-apple.com/" stringByAppendingString:r->image])) return nil;
    NSData *d = image_file(r->pieces ? @"AssetData/boot/BuildManifest.plist" : @"BuildManifest.plist");
    *about = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
    for (NSDictionary *one in (*about)[@"BuildIdentities"])
        if ([one[@"Info"][@"DeviceClass"] isEqual:@"j274ap"] && (r->pieces || [one[@"Info"][@"RestoreBehavior"] isEqual:@"Erase"])) return one[@"Manifest"];
    NSMutableArray *has = [NSMutableArray array];
    for (NSDictionary *one in (*about)[@"BuildIdentities"]) [has addObject:[NSString stringWithFormat:@"%@ %@", one[@"Info"][@"DeviceClass"], one[@"Info"][@"RestoreBehavior"]]];
    return fprintf(stderr, "Apple's image has no parts for the first Apple silicon Mac, %s\n", d ? [has componentsJoinedByString:@", "].UTF8String : "and no list of parts"), nil;
}

/* A file of the image by its path beside BuildManifest.plist, or by its name alone where that path leads elsewhere. */
static NSString *beside(NSString *path) {
    if (!path || image_entries()[path]) return path;
    for (NSString *n in image_entries()) if ([n.lastPathComponent isEqual:path.lastPathComponent]) return n;
    return nil;
}

/* The full system in the image, of which only what is asked for gets fetched. BASE and U stay with it. */
static volume *full_system(NSDictionary *pick, uint64_t *base, udif **u) {
    piece_lzfse = by_lzfse, piece_zlib = by_zlib;
    NSString *system = pick[@"OS"][@"Info"][@"Path"];
    *base = system ? image_place(system) : 0;
    *u = *base ? udif_open(from_disk, base, image_entries()[system][2].unsignedLongLongValue) : NULL;
    volume *v = *u ? volume_open(udif_read, *u) : NULL;
    if (!v) udif_close(*u), fprintf(stderr, "the system in Apple's image can't be read\n");
    return v;
}

static bool drivers_of(NSDictionary *pick, const old_release *r, NSString *disk, NSString *list) {
    NSFileManager *files = NSFileManager.defaultManager;
    uint64_t base;
    udif *u;
    volume *v = full_system(pick, &base, &u);
    if (!v) return false;
    NSMutableDictionary<NSString *, NSString *> *want = [@{r->kernel: [@"/System/Library/Kernels/" stringByAppendingString:r->kernel]} mutableCopy];
    for (NSString *line in list_of(list)) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        NSString *top = w.count > 1 && ![w[0] isEqual:@"-"] ? [w[1] componentsSeparatedByString:@"/"].firstObject : nil;
        if (top) want[top] = [@"/System/Library/Extensions/" stringByAppendingString:top];
    }
    bool ok = want.count > 1;
    for (NSString *n in want) {
        /* Under another name until all of it is there, so that a fetch that was cut off goes on where it stopped. */
        NSString *to = [disk stringByAppendingPathComponent:n], *part = [to stringByAppendingString:@".part"];
        if (!ok || [files fileExistsAtPath:to]) continue;
        [files removeItemAtPath:part error:nil];
        ok = volume_copy(v, want[n].UTF8String, part.fileSystemRepresentation) >= 0 && !rename(part.fileSystemRepresentation, to.fileSystemRepresentation);
    }
    volume_close(v), udif_close(u);
    return ok;
}

/* Our own device tree for 11.3's kernel. A newer program puts its own in the place of an older one's. */
static bool keep_tree(void) {
    dt_node *tree = own_tree(16);
    NSMutableData *t = [NSMutableData dataWithLength:dt_size(tree)];
    dt_write(tree, t.mutableBytes);
    NSString *file = in_cache(@"devicetree.raw");
    return [[NSData dataWithContentsOfFile:file] isEqual:t] || [t writeToFile:file atomically:YES];
}

int old_fetch(NSString *version) {
    const old_release *r = release_of(version);
    NSString *mark = in_cache(@"complete.txt"), *have = [NSString stringWithContentsOfFile:mark encoding:NSUTF8StringEncoding error:nil], *from = release_drivers(release_named(version));
    NSString *lender = [from isEqual:version] ? nil : from, *lent = lender ? in_cache(@"lent") : nil, *with = lender ? [@" with the graphics drivers of " stringByAppendingString:lender] : @"";
    if (have && [have containsString:@" with the graphics drivers of "] != (lender != nil)) return fprintf(stderr, "error: the files in this folder are for a start with OLD_GRAPHICS=%s\n", lender ? "off" : "on"), -1;
    if (have) return printf("%s", have.UTF8String), keep_tree() ? 0 : -1;
    NSDictionary *about, *pick = r ? manifest_of(r, &about) : nil;
    if (!pick) return -1;
    NSString *disk = in_cache(@"apple"), *list = r->drivers;
    [NSFileManager.defaultManager createDirectoryAtPath:disk withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *want = @{@"ramdisk.raw": @"RestoreRamDisk", @"trustcache.raw": @"RestoreTrustCache"};
    for (NSString *name in want) {
        NSData *d = image_file(beside(pick[want[name]][@"Info"][@"Path"]));
        if (!d || ![d writeToFile:in_cache(name) atomically:YES]) return fprintf(stderr, "%s couldn't be fetched\n", name.UTF8String), -1;
    }
    if (r->pieces ? !from_update(r->pieces, disk, false) : !drivers_of(pick, r, disk, list)) return -1;
    if (lender) {
        const old_release *from = release_of(lender);
        NSDictionary *other, *parts = from && !from->pieces ? manifest_of(from, &other) : nil;
        [NSFileManager.defaultManager createDirectoryAtPath:lent withIntermediateDirectories:YES attributes:nil error:nil];
        if (!parts || !drivers_of(parts, from, lent, LENT)) return fprintf(stderr, "no drivers from macOS %s\n", lender.UTF8String), -1;
    }
    NSData *kernel = joined(disk, list, r->kernel, lent);
    NSString *note = [NSString stringWithFormat:@"image version %@ build %@%@, %llu MB downloaded\n", about[@"ProductVersion"], about[@"ProductBuildVersion"], with, fetched_bytes() >> 20];
    if (![kernel writeToFile:in_cache(@"kernel.raw") atomically:YES] || !keep_tree()) return fprintf(stderr, "error: the kernel couldn't be joined\n"), -1;
    [NSFileManager.defaultManager removeItemAtPath:disk error:nil];
    if (lent) [NSFileManager.defaultManager removeItemAtPath:lent error:nil];
    printf("%s", note.UTF8String);
    return [note writeToFile:mark atomically:YES encoding:NSUTF8StringEncoding error:nil] ? 0 : -1;
}

static bool from_file(void *fd, uint64_t at, void *to, size_t n) { return pread(*(int *)fd, to, n, (off_t)at) == (ssize_t)n; }

/* What the programs need to draw with the graphics card, into FOLDER by its path in the system: the Metal file of the release FROM, and two libraries out of the full system of R itself (../card.h).
 * Each file has to be the one that rig/card.py made on Linux out of the same files of Apple's. */
static bool card_parts(const old_release *r, NSString *from, NSString *folder) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *to = [folder stringByAppendingString:@".new"], *cache = [to stringByAppendingPathComponent:@"library-cache"];
    NSMutableArray<NSArray<NSString *> *> *sums = [NSMutableArray array];
    for (NSString *line in list_of(@"card-files.txt")) {
        NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
        if (w.count == 3 && [w[0] isEqual:r->version]) [sums addObject:w];
    }
    if (sums.count != 3) return fprintf(stderr, "error: what macOS %s needs for the graphics card isn't known\n", r->version.UTF8String), false;
    [files removeItemAtPath:to error:nil], [files removeItemAtPath:folder error:nil];
    [files createDirectoryAtPath:[to stringByAppendingPathComponent:@"System/Library/Extensions"] withIntermediateDirectories:YES attributes:nil error:nil];
    char why[200] = "Apple's files can't be read";
    bool ok = false;
    if (r->pieces) {
        int fd = from_update([NSString stringWithFormat:@"pieces-card-%@.txt", r->version], to, true) ? open(cache.fileSystemRepresentation, O_RDONLY) : -1;
        ok = fd >= 0 && card_files(to.fileSystemRepresentation, from_file, &fd, why);
        if (fd >= 0) close(fd);
        unlink(cache.fileSystemRepresentation);
    } else {
        uint64_t base;
        udif *u = NULL;
        NSDictionary *about, *pick = manifest_of(release_of(from), &about);
        volume *v = pick ? full_system(pick, &base, &u) : NULL;
        ok = v && volume_copy(v, CARD_BUNDLE, [to stringByAppendingString:@CARD_BUNDLE].fileSystemRepresentation) > 0;
        if (ok && ![from isEqual:r->version]) {
            volume_close(v), udif_close(u);
            pick = manifest_of(r, &about), v = pick ? full_system(pick, &base, &u) : NULL;
        }
        volume_file *f = ok && v ? volume_file_open(v, CARD_CACHE) : NULL;
        ok = f && card_files(to.fileSystemRepresentation, volume_file_read, f, why);
        if (f) volume_file_close(f);
        if (v) volume_close(v), udif_close(u);
    }
    for (NSArray<NSString *> *w in ok ? sums : @[]) {
        NSData *d = [NSData dataWithContentsOfFile:[to stringByAppendingPathComponent:w[1]]];
        uint8_t hash[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(d.bytes, (CC_LONG)d.length, hash);
        NSMutableString *hex = [NSMutableString string];
        for (size_t k = 0; k < sizeof hash; k++) [hex appendFormat:@"%02x", hash[k]];
        if (!d || ![hex isEqual:w[2]]) ok = false, snprintf(why, sizeof why, "%s isn't as it should be", w[1].lastPathComponent.UTF8String);
    }
    if (!ok) return fprintf(stderr, "error: macOS %s's files for the graphics card: %s\n", r->version.UTF8String, why), false;
    return [@"" writeToFile:[to stringByAppendingPathComponent:@"complete"] atomically:YES encoding:NSUTF8StringEncoding error:nil] && !rename(to.fileSystemRepresentation, folder.fileSystemRepresentation);
}

/* The same recovery system may be here for starts without these drivers, or with them. */
static bool from_beside(void) {
    NSString *here = cache_dir(), *other = [here.lastPathComponent isEqual:@"graphics"] ? here.stringByDeletingLastPathComponent : [here stringByAppendingPathComponent:@"graphics"];
    if (getenv("UVM_CACHE")) return false;
    for (NSString *n in @[@"base-trustcache.raw", @"base.dmg"]) {
        NSString *to = in_cache(n);
        unlink(to.fileSystemRepresentation);
        if (clonefile([other stringByAppendingPathComponent:n].fileSystemRepresentation, to.fileSystemRepresentation, 0)) return false;
    }
    return printf("the recovery system is here already\n"), true;
}

int old_fetch_base(NSString *version) {
    const old_release *r = release_of(version);
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *full = in_cache(@"full"), *from = release_drivers(release_named(version));
    bool base = ![files fileExistsAtPath:in_cache(@"base.dmg")] && !from_beside(), more = from && ![files fileExistsAtPath:[full stringByAppendingPathComponent:@"complete"]];
    NSDictionary *about, *pick = base && r ? manifest_of(r, &about) : nil;
    if (base) {
        if (!pick) return -1;
        NSData *list = image_file(beside(pick[@"BaseSystemTrustCache"][@"Info"][@"Path"] ?: pick[@"StaticTrustCache"][@"Info"][@"Path"]));
        NSString *path = beside(pick[@"BaseSystem"][@"Info"][@"Path"]);
        if (!list || ![list writeToFile:in_cache(@"base-trustcache.raw") atomically:YES] || !path || image_save(@"base.dmg", path)) return -1;
    }
    if (more && !card_parts(r, from, full)) return -1;
    if (more) printf("the graphics drivers' files for programs are here, %llu MB downloaded\n", fetched_bytes() >> 20);
    return 0;
}

int old_fetch_card(NSString *version) {
    NSString *from = release_drivers(release_named(version)), *folder = in_cache(@"card");
    if (!from || [from isEqual:version] || [NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:@"complete"]]) return 0;
    return card_parts(release_of(version), from, folder) ? 0 : -1;
}

NSArray<NSString *> *old_full_files(void) {
    NSMutableArray *all = [NSMutableArray array];
    NSString *full = in_cache(@"full");
    if (!release_drivers(release_named(@(getenv("UVM_MACOS") ?: "")))) return all;
    for (NSString *p in [[NSFileManager.defaultManager subpathsAtPath:full] sortedArrayUsingSelector:@selector(compare:)]) {
        struct stat s;
        if ([p containsString:@"/"] && !stat([full stringByAppendingPathComponent:p].fileSystemRepresentation, &s) && S_ISREG(s.st_mode)) [all addObject:p];
    }
    return all;
}

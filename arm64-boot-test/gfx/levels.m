/* What the framework's device allows for each level of its descriptor: a guest whose driver is newer than the level gets errors like
 * "Task size too large". Prints a line for each setting that changes the device's features. */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <ParavirtualizedGraphics/ParavirtualizedGraphics.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>

static NSString *facts(id<PGDevice> dev) {
    NSMutableString *s = [NSMutableString string];
    unsigned n;
    objc_property_t *q = class_copyPropertyList(object_getClass(dev), &n);
    for (unsigned i = 0; i < n; i++) {
        const char *name = property_getName(q[i]), *kind = property_getAttributes(q[i]);
        if ((strncmp(kind, "TB", 2) && strncmp(kind, "TQ", 2) && strncmp(kind, "Ti", 2)) || strstr(name, "TraceId") || !strcmp(name, "hash")) continue;
        @try { [s appendFormat:@" %s=%@", name, [(id)dev valueForKey:@(name)]]; } @catch (NSException *e) { }
    }
    free(q);
    if ([(id)dev respondsToSelector:NSSelectorFromString(@"features")]) {
        const uint8_t *f = ((const uint8_t *(*)(id, SEL))objc_msgSend)(dev, NSSelectorFromString(@"features"));
        [s appendString:@"\n    features"];
        for (int i = 0; f && i < 52; i++) [s appendFormat:@"%s%02x", i % 8 ? "" : " ", f[i]];
    }
    return s;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        id<PGDevice> (*make)(PGDeviceDescriptor *) = dlsym(RTLD_DEFAULT, "PGCreateDeviceWithDescriptor");
        NSArray *flags = @[@"enableArgumentBuffers", @"enableProcessIsolation", @"enableProtectedContent", @"enableResourceDetachment"];
        PGDeviceDescriptor *plain = [PGDeviceDescriptor new];
        printf("without changes: deviceFeatureLevel=%s", [[(id)plain valueForKey:@"deviceFeatureLevel"] description].UTF8String);
        for (NSString *f in flags) printf(" %s=%s", f.UTF8String, [[(id)plain valueForKey:f] description].UTF8String);
        printf("\n");
        NSString *before = nil;
        for (int level = -1; level < (argc > 1 ? 0 : 6); level++) {
            for (NSUInteger f = 0; f <= (level < 0 ? flags.count : 0); f++) {
                @autoreleasepool {
                    PGDeviceDescriptor *d = [PGDeviceDescriptor new];
                    d.device = MTLCreateSystemDefaultDevice();
                    d.raiseInterrupt = ^(uint32_t v) { };
                    [(id)d setValue:@YES forKey:@"usingIOSurfaceMapper"];
                    if (level >= 0) [(id)d setValue:@(level) forKey:@"deviceFeatureLevel"];
                    if (f) [(id)d setValue:@YES forKey:flags[f - 1]];
                    @try {
                        id<PGDevice> dev = make(d);
                        NSString *now = dev ? facts(dev) : @" no device";
                        if (![now isEqual:before]) printf("level %d%s%s:%s\n", level, f ? " with " : "", f ? [flags[f - 1] UTF8String] : "", now.UTF8String);
                        before = now;
                    } @catch (NSException *e) { printf("level %d: %s\n", level, e.reason.UTF8String); }
                    fflush(stdout);
                }
            }
        }
    }
    return 0;
}

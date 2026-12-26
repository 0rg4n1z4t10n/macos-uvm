/* What this Mac's ParavirtualizedGraphics framework offers for the arm64 device: names of its classes and methods, and whether a
 * device can be made here. */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <ParavirtualizedGraphics/ParavirtualizedGraphics.h>
#include <dlfcn.h>
#include <objc/runtime.h>

static void methods(Class c, const char *sign) {
    unsigned n;
    Method *m = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) printf("  %s%s %s\n", sign, sel_getName(method_getName(m[i])), method_getTypeEncoding(m[i]) ?: "");
    free(m);
}

static void show(const char *name) {
    Class c = objc_getClass(name);
    if (!c) { printf("class %s: absent\n", name); return; }
    printf("class %s : %s\n", name, class_getName(class_getSuperclass(c)));
    unsigned n;
    Protocol *__unsafe_unretained *p = class_copyProtocolList(c, &n);
    for (unsigned i = 0; i < n; i++) printf("  <%s>\n", protocol_getName(p[i]));
    objc_property_t *q = class_copyPropertyList(c, &n);
    for (unsigned i = 0; i < n; i++) printf("  @%s %s\n", property_getName(q[i]), property_getAttributes(q[i]));
    methods(object_getClass(c), "+");
    methods(c, "-");
}

int main(void) {
    @autoreleasepool {
        printf("%s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
        for (id<MTLDevice> d in MTLCopyAllDevices()) printf("metal %s\n", d.name.UTF8String);
        const char *path = class_getImageName(objc_getClass("PGDeviceDescriptor"));
        unsigned n = 0;
        const char **all = path ? objc_copyClassNamesForImage(path, &n) : NULL;
        printf("%u classes:", n);
        for (unsigned i = 0; i < n; i++) printf(" %s", all[i]);
        printf("\n");
        for (unsigned i = 0; i < n; i++)
            if (strstr(all[i], "Descriptor") || strstr(all[i], "IOSurface") || strstr(all[i], "Host") || strstr(all[i], "Display") || strstr(all[i], "Memory")) show(all[i]);
        for (const char *const *f = (const char *[]){"PGNewDevice", "PGCreateDeviceWithDescriptor", "PGCreateIOSurfaceHostDevice", "PGNewDeviceDescriptor", "PGNewIOSurfaceHostDevice", "PGNewIOSurfaceHostDeviceDescriptor", "PGCopyOptionROMURL", NULL}; *f; f++)
            printf("function %s %s\n", *f, dlsym(RTLD_DEFAULT, *f) ? "yes" : "no");
        id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
        PGDeviceDescriptor *d = [PGDeviceDescriptor new];
        d.device = gpu;
        printf("mmio length %#lx\n", (unsigned long)d.mmioLength);
        d.raiseInterrupt = ^(uint32_t v) { printf("interrupt %u\n", v); };
        if ([d respondsToSelector:NSSelectorFromString(@"setUsingIOSurfaceMapper:")]) [d setValue:@YES forKey:@"usingIOSurfaceMapper"];
        @try {
            id<PGDevice> (*make)(PGDeviceDescriptor *) = dlsym(RTLD_DEFAULT, "PGCreateDeviceWithDescriptor") ?: dlsym(RTLD_DEFAULT, "PGNewDevice");
            id<PGDevice> dev = make(d);
            printf("device %s\n", dev ? class_getName(object_getClass(dev)) : "none");
            if (dev) {
                show(class_getName(object_getClass(dev)));
                for (unsigned at = 0x1000; at < 0x1100; at += 4) { uint32_t v = [dev mmioReadAtOffset:at]; if (v) printf("  reg %#x = %#x\n", at, v); }
                PGDisplayDescriptor *dd = [PGDisplayDescriptor new];
                dd.name = @"uvm";
                dd.sizeInMillimeters = NSMakeSize(400, 250);
                dd.queue = dispatch_get_main_queue();
                id<PGDisplay> disp = [dev newDisplayWithDescriptor:dd port:0 serialNum:1];
                printf("display %s\n", disp ? class_getName(object_getClass(disp)) : "none");
            }
        } @catch (NSException *e) { printf("exception %s\n", e.reason.UTF8String); }
    }
    return 0;
}

/* What Virtualization says of itself about its private setting for a processor emulator: classes, their methods and properties, by name. With `check`, its own public check of such a setting. Starts no VM. */
#import <Foundation/Foundation.h>
#import <Virtualization/Virtualization.h>
#import <objc/runtime.h>

static void methods(Class c, const char *sign, BOOL (^wanted)(const char *)) {
    unsigned n = 0;
    Method *all = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) {
        const char *name = sel_getName(method_getName(all[i]));
        if (wanted(name)) printf("NAMES   %s%s  %s\n", sign, name, method_getTypeEncoding(all[i]));
    }
    free(all);
}

static void describe(Class c) {
    unsigned n = 0;
    printf("NAMES class %s : %s\n", class_getName(c), class_getSuperclass(c) ? class_getName(class_getSuperclass(c)) : "nothing");
    objc_property_t *p = class_copyPropertyList(c, &n);
    for (unsigned i = 0; i < n; i++) printf("NAMES   property %s  %s\n", property_getName(p[i]), property_getAttributes(p[i]));
    free(p);
    Ivar *v = class_copyIvarList(c, &n);
    for (unsigned i = 0; i < n; i++) printf("NAMES   holds %s\n", ivar_getName(v[i]));
    free(v);
    methods(object_getClass(c), "+", ^(const char *s) { return (BOOL)(s != NULL); });
    methods(c, "-", ^(const char *s) { return (BOOL)(s != NULL); });
}

static void list(void) {
    static const char *const wanted[] = {"Emulator", "BinaryBootLoader", "CPUExitContext", "GenericPlatform", "CustomMMIO", "CPUConfiguration"};
    unsigned n = 0;
    const char *image = class_getImageName([VZVirtualMachine class]);
    const char **names = objc_copyClassNamesForImage(image, &n);
    printf("NAMES %u classes in %s\n", n, image);
    for (unsigned i = 0; i < n; i++)
        for (size_t k = 0; k < sizeof wanted / sizeof *wanted; k++)
            if (strstr(names[i], wanted[k])) { describe(objc_getClass(names[i])); break; }
    printf("NAMES private classes:");
    for (unsigned i = 0; i < n; i++) if (names[i][0] == '_') printf(" %s", names[i]);
    printf("\n");
    free(names);
    for (Class c in @[[VZVirtualMachineConfiguration class], [VZVirtualMachine class], [VZMacPlatformConfiguration class], [VZGenericPlatformConfiguration class], [VZEFIBootLoader class]]) {
        printf("NAMES private methods of %s\n", class_getName(c));
        methods(c, "-", ^(const char *s) { return (BOOL)(s[0] == '_'); });
        methods(object_getClass(c), "+", ^(const char *s) { return (BOOL)(s[0] == '_'); });
    }
    NSString *home = [[NSString stringWithUTF8String:image] stringByDeletingLastPathComponent];
    while (home.length > 1 && ![home hasSuffix:@".framework"]) home = home.stringByDeletingLastPathComponent;
    for (NSString *f in [[NSFileManager defaultManager] enumeratorAtPath:home]) {
        NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:[home stringByAppendingPathComponent:f] error:nil];
        if (a.fileType == NSFileTypeRegular) printf("NAMES file %s  %llu\n", f.UTF8String, a.fileSize);
    }
}

static void check(void) {
    Class kind = NSClassFromString(@"_VZCustomCPUEmulatorConfiguration");
    if (!kind) { printf("NAMES check: the class isn't there\n"); return; }
    VZVirtualMachineConfiguration *vm = [VZVirtualMachineConfiguration new];
    NSError *error = nil;
    vm.CPUCount = 1, vm.memorySize = 1ull << 30;
    vm.bootLoader = [[VZLinuxBootLoader alloc] initWithKernelURL:[NSURL fileURLWithPath:@"/bin/ls"]];
    printf("NAMES check without an emulator: %s\n", [vm validateWithError:&error] ? "accepted" : error.description.UTF8String);
    id emulator = [kind new];
    printf("NAMES check: an empty one is %s\n", [emulator description].UTF8String);
    for (NSString *key in @[@"emulatorURL", @"memorySize", @"options"]) {
        @try { printf("NAMES check: %s at first is %s\n", key.UTF8String, [[emulator valueForKey:key] description].UTF8String ?: "nothing"); }
        @catch (NSException *e) { printf("NAMES check: %s: %s\n", key.UTF8String, e.reason.UTF8String); }
    }
    @try {
        [emulator setValue:[NSURL fileURLWithPath:@"/bin/ls"] forKey:@"emulatorURL"];
        [vm setValue:emulator forKey:@"_CPUEmulator"];
        error = nil;
        printf("NAMES check with an emulator: %s\n", [vm validateWithError:&error] ? "accepted" : error.description.UTF8String);
    } @catch (NSException *e) { printf("NAMES check: %s\n", e.reason.UTF8String); }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        alarm(30);
        if (argc > 1 && !strcmp(argv[1], "check")) check(); else list();
        printf("NAMES end\n");
    }
    return 0;
}

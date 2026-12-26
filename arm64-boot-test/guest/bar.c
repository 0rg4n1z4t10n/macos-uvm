/* A library for recovery's MenuBarAgent alone. Its window has bit 20 in its style, and AppKit then leaves it to the window server to show it, which never happens here. */
#include <stdint.h>

extern void *dlsym(void *, const char *);

static void *find(const char *name) { return (void *)((uintptr_t)dlsym((void *)-2, name) & 0x7fffffffffull); }

static void *sign(void *function) {
    register void *x0 __asm__("x0") = function;
    __asm__(".inst 0xdac123e0" : "+r"(x0)); // paciza x0: Apple's own programs only call signed pointers
    return x0;
}

static int yes(void) { return 1; }

__attribute__((constructor)) static void start(void) {
    void *(*class_named)(const char *) = find("objc_getClass"), *(*selector)(const char *) = find("sel_registerName");
    void *(*method_of)(void *, void *) = find("class_getInstanceMethod"), *(*replace)(void *, void *) = find("method_setImplementation");
    void *method = method_of(class_named("NSWindow"), selector("_shouldReallyOrderWindow"));
    if (method) replace(method, sign((void *)yes));
}

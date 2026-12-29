/* An Intel program with a window, a button and a job for the graphics card, without any header of AppKit's. Its text says what it is; the window stays SECONDS. */
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

typedef void *id;
typedef struct { double x, y, w, h; } rect;
static id (*cls)(const char *);
static id (*sel)(const char *);
static void *msg;
#define M(type, ...) ((type (*)(id, id, ##__VA_ARGS__))msg)
static id text(const char *s) { return M(id, const char *)(cls("NSString"), sel("stringWithUTF8String:"), s); }

int main(int argc, char **argv) {
    void *objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW);
    if (!dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_NOW)) return printf("no AppKit: %s\n", dlerror()), 1;
    void *metal = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW);
    cls = dlsym(objc, "objc_getClass"), sel = dlsym(objc, "sel_registerName"), msg = dlsym(objc, "objc_msgSend");
    int translated = -1; size_t n = sizeof translated;
    sysctlbyname("sysctl.proc_translated", &translated, &n, NULL, 0);
    char line[400], card[200] = "no graphics card";
    id (*device)(void) = metal ? dlsym(metal, "MTLCreateSystemDefaultDevice") : NULL, d = device ? device() : NULL;
    if (d) {
        id buffer = M(id, unsigned long, unsigned long)(d, sel("newBufferWithLength:options:"), 4096, 0), queue = M(id)(d, sel("newCommandQueue")), work = M(id)(queue, sel("commandBuffer")), blit = M(id)(work, sel("blitCommandEncoder"));
        struct { unsigned long at, len; } all = {0, 4096};
        ((void (*)(id, id, id, unsigned long, unsigned long, unsigned char))msg)(blit, sel("fillBuffer:range:value:"), buffer, all.at, all.len, 0x5a);
        M(void)(blit, sel("endEncoding")), M(void)(work, sel("commit")), M(void)(work, sel("waitUntilCompleted"));
        const unsigned char *p = M(void *)(buffer, sel("contents"));
        int right = 0;
        for (int i = 0; i < 4096; i++) right += p[i] == 0x5a;
        id name = M(id)(d, sel("name"));
        snprintf(card, sizeof card, "%s filled %d of 4096 bytes", M(const char *)(name, sel("UTF8String")), right);
    }
    snprintf(line, sizeof line, "%s program, translated %d\n%s",
#ifdef __x86_64__
             "Intel",
#else
             "ARM",
#endif
             translated, card);
    printf("%s\n", line), fflush(stdout);
    id pool = M(id)(M(id)(cls("NSAutoreleasePool"), sel("alloc")), sel("init")), app = M(id)(cls("NSApplication"), sel("sharedApplication"));
    M(void, long)(app, sel("setActivationPolicy:"), 0);
    rect r = {300, 300, 520, 220}, inner = {30, 90, 460, 100}, low = {30, 30, 160, 32};
    id w = M(id, rect, unsigned long, unsigned long, signed char)(M(id)(cls("NSWindow"), sel("alloc")), sel("initWithContentRect:styleMask:backing:defer:"), r, 7, 2, 0);
    M(void, id)(w, sel("setTitle:"), text("Rosetta in a VM"));
    id label = M(id, id)(cls("NSTextField"), sel("wrappingLabelWithString:"), text(line)), button = M(id, id, id, id)(cls("NSButton"), sel("buttonWithTitle:target:action:"), text("A button"), NULL, NULL);
    M(void, rect)(label, sel("setFrame:"), inner), M(void, rect)(button, sel("setFrame:"), low);
    id view = M(id)(w, sel("contentView"));
    M(void, id)(view, sel("addSubview:"), label), M(void, id)(view, sel("addSubview:"), button);
    M(void, id)(w, sel("makeKeyAndOrderFront:"), NULL), M(void, signed char)(app, sel("activateIgnoringOtherApps:"), 1);
    M(void, id, id, double)(app, sel("performSelector:withObject:afterDelay:"), sel("terminate:"), NULL, argc > 1 ? atof(argv[1]) : 10);
    (void)pool;
    M(void)(app, sel("run"));
    return 0;
}

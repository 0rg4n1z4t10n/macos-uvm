#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef void *id;
typedef const char *SEL;
extern id MTLCreateSystemDefaultDevice(void);
extern id objc_getClass(const char *);
extern id object_getClass(id);
extern id class_getInstanceMethod(id, SEL);
extern void *method_getImplementation(id);
extern id method_setImplementation(id, void *);
extern const char *class_getName(id);
extern SEL sel_registerName(const char *);

static void *sign(void *p) { __asm__("paciza %0" : "+r"(p)); return p; }
static void *plain(void *p) { __asm__("xpaci %0" : "+r"(p)); return p; }

typedef id (*make_t)(id, SEL, void *, unsigned long, unsigned long, id);
typedef void (*dealloc_t)(id, SEL);

enum { MAX = 4096 };
static struct lent { id buffer; unsigned char *p, *copy; size_t n; void *caller; int gone, told; } lent[MAX];
static int count, returned, late;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static make_t make;
static dealloc_t gone;

static void say(const char *f, ...) {
    char s[400];
    va_list a;
    va_start(a, f);
    int n = vsnprintf(s, sizeof s, f, a);
    va_end(a);
    write(2, s, (size_t)n);
}

static id lend(id self, SEL s, void *p, unsigned long n, unsigned long options, id done) {
    id b = make(self, s, p, n, options, KEEP ? 0 : done);
    if (!done) return b;
    pthread_mutex_lock(&lock);
    if (count < MAX) lent[count++] = (struct lent){b, p, 0, n, __builtin_return_address(0), 0, 0};
    pthread_mutex_unlock(&lock);
    if (count <= 6) say("lentwatch: %p +%lu options %lu\n", p, n, options);
    return b;
}

static void over(id self, SEL s) {
    struct lent *l = 0;
    pthread_mutex_lock(&lock);
    for (int i = count; i-- > 0;)
        if (lent[i].buffer == self && !lent[i].gone) { l = &lent[i]; break; }
    pthread_mutex_unlock(&lock);
    gone(self, s);
    if (l && KEEP) {
        l->copy = malloc(l->n);
        memcpy(l->copy, l->p, l->n);
        l->gone = 1;
        returned++;
    }
}

static void *watch(void *x) {
    for (int round = 0;; round++) {
        usleep(5000);
        for (int i = 0; i < count; i++) {
            struct lent *l = &lent[i];
            if (l->gone != 1 || l->told || !memcmp(l->copy, l->p, l->n)) continue;
            size_t f = 0, c = 0;
            for (size_t k = l->n; k-- > 0;) if (l->copy[k] != l->p[k]) f = k, c++;
            l->told = 1;
            late++;
            say("lentwatch: LATE block %d of %zu bytes: %zu changed after its return, first at %zu: %02x to %02x\n", i, l->n, c, f, l->copy[f], l->p[f]);
        }
        if (round % 100 == 99) say("lentwatch: lent %d, returned %d, written late %d\n", count, returned, late);
    }
    return x;
}

static void hook(id c, const char *name, void *to, void **old) {
    SEL s = sel_registerName(name);
    id m = class_getInstanceMethod(c, s);
    if (!m) { say("lentwatch: no %s in %s\n", name, class_getName(c)); return; }
    *old = plain(method_getImplementation(m));
    method_setImplementation(m, sign(to));
}

__attribute__((constructor)) static void start(void) {
    id dev = MTLCreateSystemDefaultDevice();
    if (!dev) { say("lentwatch: no device\n"); return; }
    id c = object_getClass(dev), b = objc_getClass("IOGPUMetalBuffer");
    say("lentwatch: %s, %p\n", class_getName(c), b);
    hook(c, "newBufferWithBytesNoCopy:length:options:deallocator:", (void *)lend, (void **)&make);
    if (b) hook(b, "dealloc", (void *)over, (void **)&gone);
    pthread_t t;
    pthread_create(&t, 0, (void *(*)(void *))sign((void *)watch), 0);
}

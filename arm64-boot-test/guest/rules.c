/* uvm-rules.dylib: macOS's services translate the rules of their sandbox from text at each start, 10 ms each. The library that hands them to the kernel loads the translator by its path, and in our
 * base disk that path is this library. It gives back a translation that an earlier VM left on the first layer's disk, if the name, the parameters and all else asked for are the same, and else has Apple's
 * translator do it and leaves the result in FRESH. The kernel gets the same bytes and enforces the same rules.
 * All other functions of Apple's library are handed on (platform.py makes the link to it one that does). */
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <malloc/malloc.h>
#include <os/lock.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include "rules.h"

#define APPLES "/usr/lib/libsandbox.1.dylib"
#define KEPT "/Volumes/layer-1/rules"
#define FRESH "/private/tmp/uvm-rules"

typedef struct { char *builtin; void *data; size_t size; } profile;
typedef struct { void *params; bool whole; size_t len; char text[8192]; } given;

extern int sandbox_apply(void *);
void uvm_rules_links_apples(void) { sandbox_apply(NULL); }

static given all[4];
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;

static void *apple(const char *name) {
    static void *from;
    if (!from) from = dlopen(APPLES, RTLD_LAZY);
    return from ? (void *)((uintptr_t)dlsym(from, name) & 0x7fffffffffull) : NULL;
}

static given *of(void *params, bool new) {
    for (int i = 0; i < 4; i++) if (all[i].params == params) return all + i;
    for (int i = 0; new && i < 4; i++) if (!all[i].params) return all + i;
    return NULL;
}

void *sandbox_create_params(void) {
    void *(*make)(void) = apple("sandbox_create_params"), *p = make ? make() : NULL;
    os_unfair_lock_lock(&lock);
    given *g = p ? of(p, true) : NULL;
    if (g) g->params = p, g->whole = true, g->len = 0;
    os_unfair_lock_unlock(&lock);
    return p;
}

int sandbox_set_param(void *params, const char *key, const char *value) {
    int (*set)(void *, const char *, const char *) = apple("sandbox_set_param");
    os_unfair_lock_lock(&lock);
    given *g = of(params, false);
    if (g) {
        int n = snprintf(g->text + g->len, sizeof g->text - g->len, "%s=%s\n", key ?: "", value ?: "");
        if (n < 0 || (size_t)n >= sizeof g->text - g->len) g->whole = false;
        else g->len += (size_t)n;
    }
    os_unfair_lock_unlock(&lock);
    return set ? set(params, key, value) : -1;
}

void sandbox_free_params(void *params) {
    void (*drop)(void *) = apple("sandbox_free_params");
    os_unfair_lock_lock(&lock);
    given *g = of(params, false);
    if (g) g->params = NULL;
    os_unfair_lock_unlock(&lock);
    if (drop) drop(params);
}

/* "NAME\n" and the parameters. False if we don't know all of them. */
static bool question(const char *name, void *params, char *text, size_t size) {
    bool whole = true;
    size_t n = (size_t)snprintf(text, size, "%s\n", name);
    if (n >= size) return false;
    if (!params) return true;
    os_unfair_lock_lock(&lock);
    given *g = of(params, false);
    if ((whole = g && g->whole && g->len < size - n)) memcpy(text + n, g->text, g->len), text[n + g->len] = 0;
    os_unfair_lock_unlock(&lock);
    return whole;
}

static profile *ours;

static profile *kept(const char *text) {
    int fd = open(KEPT, O_RDONLY | O_CLOEXEC);
    struct stat s;
    if (fd < 0) return NULL;
    const uint8_t *f = fstat(fd, &s) || s.st_size < 1 ? MAP_FAILED : mmap(NULL, (size_t)s.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (f == MAP_FAILED) return NULL;
    const rule *r = rule_find(f, (size_t)s.st_size, text);
    profile *p = r ? calloc(1, 64) : NULL;
    if (!p) return munmap((void *)f, (size_t)s.st_size), NULL;
    p->builtin = r->builtin_len ? (char *)rule_builtin(r) : NULL;
    p->data = (void *)rule_data(r);
    p->size = r->data_len;
    return ours = p;
}

static void leave(const char *text, const profile *p) {
    size_t of_it = malloc_size(p), builtin = 0;
    for (size_t i = sizeof *p; i < of_it; i++) if (((const char *)p)[i]) return;
    if (of_it < sizeof *p || !p->data || !p->size || p->size > RULE_MOST || malloc_size(p->data) < p->size) return;
    if (p->builtin) builtin = strlen(p->builtin) + 1;
    size_t len;
    rule *r = rule_make(text, p->builtin, builtin, p->data, p->size, &len);
    char at[128], part[160];
    if (!r) return;
    mkdir(FRESH, 01777), chmod(FRESH, 01777);
    snprintf(at, sizeof at, FRESH "/%016llx", (unsigned long long)r->key);
    snprintf(part, sizeof part, FRESH "/.%d", getpid());
    int fd = open(part, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
    if (fd >= 0) {
        bool whole = write(fd, r, len) == (ssize_t)len;
        close(fd);
        if (!whole || rename(part, at)) unlink(part);
    }
    free(r);
}

void *sandbox_compile_named(const char *name, void *params, char **error, uintptr_t more) {
    profile *(*compile)(const char *, void *, char **, uintptr_t) = apple("sandbox_compile_named");
    static char text[sizeof all[0].text + 256];
    bool known = name && question(name, params, text, sizeof text);
    profile *p = known ? kept(text) : NULL;
    int was = errno;
    if (p) {
        if (error) *error = NULL;
        return p;
    }
    p = compile ? compile(name, params, error, more) : NULL;
    if (p && known) leave(text, p);
    errno = was;
    return p;
}

void sandbox_free_profile(void *p) {
    void (*drop)(void *) = apple("sandbox_free_profile");
    if (p && p == ours) return;
    if (drop) drop(p);
}

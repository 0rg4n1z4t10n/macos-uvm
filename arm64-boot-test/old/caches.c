/* caches FULL RECOVERY: which libraries only one of two library caches holds, and which of the shared ones are of another build (UUID). Names only. macOS 11 and later. */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>

typedef struct { const char *name; const uint8_t *uuid; uint32_t size; } entry;
typedef struct { entry *all; uint64_t count; } table;

static int by_name(const void *a, const void *b) { return strcmp(((const entry *)a)->name, ((const entry *)b)->name); }

static table read_table(const char *path) {
    int fd = open(path, O_RDONLY);
    struct stat s;
    if (fd < 0 || fstat(fd, &s) || s.st_size < 512) exit((perror(path), 1));
    uint64_t size = (uint64_t)s.st_size, at, count;
    const uint8_t *p = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (p == MAP_FAILED) exit((perror(path), 1));
    memcpy(&at, p + 136, 8), memcpy(&count, p + 144, 8);
    if (memcmp(p, "dyld_v1", 7) || at > size || count > 20000 || 32 * count > size - at) exit((fprintf(stderr, "%s: not a library cache of a known form\n", path), 1));
    table t = {calloc(count, sizeof *t.all), count};
    if (!t.all) exit(1);
    for (uint64_t i = 0; i < count; i++) {
        uint32_t name, text;
        memcpy(&text, p + at + 32 * i + 24, 4), memcpy(&name, p + at + 32 * i + 28, 4);
        if (name >= size) exit(1);
        t.all[i] = (entry){(const char *)p + name, p + at + 32 * i, text};
    }
    qsort(t.all, count, sizeof *t.all, by_name);
    printf("%s: %llu libraries, %llu MB in this file\n", path, (unsigned long long)count, (unsigned long long)size / 1000000);
    return t;
}

int main(int argc, char **argv) {
    if (argc != 3) return fprintf(stderr, "usage: %s FULL RECOVERY\n", argv[0]), 2;
    table full = read_table(argv[1]), small = read_table(argv[2]);
    uint64_t same = 0, other = 0, only = 0;
    for (uint64_t i = 0; i < small.count; i++) {
        entry *a = small.all + i, *b = bsearch(a, full.all, full.count, sizeof *a, by_name);
        if (!b) only++, printf("only in recovery's: %s (%u KB)\n", a->name, a->size / 1000);
        else if (memcmp(a->uuid, b->uuid, 16)) other++, printf("another build: %s (code %u KB, in the full one %u KB)\n", a->name, a->size / 1000, b->size / 1000);
        else same++;
    }
    printf("recovery's cache: %llu the same as in the full one, %llu of another build, %llu only there\n", (unsigned long long)same, (unsigned long long)other, (unsigned long long)only);
}

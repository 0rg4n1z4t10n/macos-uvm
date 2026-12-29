/* uvm-rosetta FILE...: in the VM's own copies of Rosetta's two translators, libRosettaAot.dylib and libRosettaRuntime, makes a comparison with NaN right (docs/apple-silicon/rosetta.md). Each has one
 * function that writes an instruction of the translation. Its first instruction becomes a jump into the empty end of the file's code, where append_code stands. The file keeps its signature, which no
 * longer fits: our VM doesn't compare pages with it. A file that doesn't look as expected stays as it is. */
#include <fcntl.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../src/compared.h"

enum { STORES = 0xb8286934 /* str w20, [x9, x8] */, FIRST = 0xa9be4ff4 /* stp x20, x19, [sp, #-32]! */ };

static const char *change(uint8_t *f, size_t size) {
    struct mach_header_64 *h = (void *)f;
    if (size < sizeof *h || h->magic != MH_MAGIC_64 || h->cputype != CPU_TYPE_ARM64) return "not a program for this processor";
    uint64_t end = 0, room = 0, from = 0, to = 0;
    uint8_t *c = f + sizeof *h;
    for (uint32_t i = 0; i < h->ncmds; c += ((struct load_command *)c)->cmdsize, i++) {
        struct segment_command_64 *s = (void *)c;
        if (s->cmd != LC_SEGMENT_64 || strcmp(s->segname, "__TEXT")) continue;
        room = s->fileoff + s->filesize;
        struct section_64 *x = (void *)(s + 1);
        for (uint32_t n = 0; n < s->nsects; n++) {
            if (x[n].offset + x[n].size > end) end = x[n].offset + x[n].size;
            if (!strncmp(x[n].sectname, "__text", 16)) from = x[n].offset, to = from + x[n].size;
        }
    }
    end = (end + 15) & ~15ull;
    if (!to || to > size || room > size || end + sizeof append_code > room) return "no room";
    for (uint64_t i = end; i < end + sizeof append_code; i++) if (f[i]) return "no room";
    uint32_t *w = (uint32_t *)f, *stores = NULL, *first = NULL;
    for (uint64_t i = from / 4; i < to / 4; i++) if (w[i] == STORES) { if (stores) return "two places"; stores = w + i; }
    for (int i = 1; stores && i < 24 && !first; i++) if (stores[-i] == FIRST) first = stores - i;
    if (!first) return "another Rosetta";
    uint32_t *at = w + end / 4;
    memcpy(at, append_code, sizeof append_code);
    int64_t way = at - first;
    if (at[0] || at[1]) return "no way back";
    at[0] = *first;
    at[1] = 0x14000000 | ((uint32_t)-way & 0x3ffffff);
    *first = 0x14000000 | ((uint32_t)(way + APPENDED) & 0x3ffffff);
    return NULL;
}

/* A page that was written through a mapping counts as changed, whatever its hash, so the file is written anew. */
static const char *renew(const char *path) {
    static uint8_t f[4 << 20];
    char fresh[1024];
    struct stat s;
    int fd = open(path, O_RDONLY);
    ssize_t size = fd < 0 ? -1 : read(fd, f, sizeof f);
    if (size <= 0 || size == sizeof f || fstat(fd, &s)) return "can't be read";
    close(fd);
    const char *why = change(f, (size_t)size);
    if (why) return why;
    snprintf(fresh, sizeof fresh, "%s.new", path);
    fd = open(fresh, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0 || write(fd, f, (size_t)size) != size || fchown(fd, s.st_uid, s.st_gid) || fchmod(fd, s.st_mode & 07777) || fsync(fd) || close(fd) || rename(fresh, path)) return "can't be written";
    return NULL;
}

int main(int argc, char **argv) {
    int bad = 0;
    for (int i = 1; i < argc; i++) {
        const char *why = renew(argv[i]);
        if (why) fprintf(stderr, "%s stays as it is: %s\n", argv[i], why), bad = 1;
    }
    return bad;
}

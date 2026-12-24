/* Test tool, not part of uvm-init: which parts of files are in memory.
 *   resident [-l|-u] FILE...      -l lists the ranges, as offset and length in KB, -u only those of pages that were used,
 *                                 not only read ahead */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define PART (64ul << 20)

int main(int argc, char **argv)
{
    int used = argc > 1 && !strcmp(argv[1], "-u"), list = used || (argc > 1 && !strcmp(argv[1], "-l"));
    size_t page = (size_t)getpagesize();
    for (int i = 1 + list; i < argc; i++) {
        struct stat st;
        int fd = open(argv[i], O_RDONLY);
        if (fd < 0 || fstat(fd, &st) || !st.st_size) {
            perror(argv[i]);
            continue;
        }
        size_t size = (size_t)st.st_size, in = 0, ranges = 0, chunks = 0, start = 0, last_chunk = (size_t)-1;
        int open_range = 0;
        char *vec = malloc(PART / page + 1);
        for (size_t at = 0; at < size; at += PART) {
            size_t len = size - at < PART ? size - at : PART;
            char *m = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, (off_t)at);
            if (m == MAP_FAILED || mincore(m, len, (void *)vec)) {
                perror(argv[i]);
                break;
            }
            munmap(m, len);
            for (size_t p = 0; p * page < len; p++) {
                size_t off = at + p * page;
                int here = (vec[p] & MINCORE_INCORE) && (!used || vec[p] & (MINCORE_REFERENCED | MINCORE_REFERENCED_OTHER));
                in += (size_t)here;
                if (here && off >> 16 != last_chunk) {
                    last_chunk = off >> 16;
                    chunks++;
                }
                if (here != open_range) {
                    if (here)
                        start = off, ranges++;
                    else if (list)
                        printf("%zu %zu\n", start >> 10, (off - start) >> 10);
                    open_range = here;
                }
            }
        }
        if (open_range && list)
            printf("%zu %zu\n", start >> 10, (size - start) >> 10);
        fprintf(list ? stderr : stdout, "%s: %.1f of %.1f MB %s, %zu ranges, in %zu parts of 64 KB (%.1f MB)\n", argv[i],
                (double)(in * page) / 1048576, (double)size / 1048576, used ? "used" : "in memory", ranges, chunks, (double)chunks / 16);
        free(vec);
        close(fd);
    }
    return 0;
}

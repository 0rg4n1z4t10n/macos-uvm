/* What a start reads from macOS's disk, asked for early by processors that have nothing to do yet, since the first look at each page waits for the disk.
 * uvm-ahead list: the parts of macOS's own files that are in memory now, each file's path and then lines with an offset and a length in KB.
 * uvm-ahead read BYTES: reads all parts of such a list, which comes from standard input. It leaves nothing behind but what the kernel keeps in memory anyway. */
#include <fcntl.h>
#include <fts.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

enum { PAGE = 16384, NEAR = 3, PIECE = 1 << 18, PARTS = 1 << 16, FILES = 1 << 14, READERS = 3 };

static void list(const char *path, off_t size) {
    static char in[1 << 18];
    long pages = (long)((size + PAGE - 1) / PAGE);
    int fd = pages > 0 && pages <= (long)sizeof in ? open(path, O_RDONLY | O_NOFOLLOW) : -1, told = 0;
    void *at = fd < 0 ? MAP_FAILED : mmap(NULL, (size_t)size, PROT_READ, MAP_SHARED, fd, 0);
    if (at != MAP_FAILED && !mincore(at, (size_t)size, in)) {
        for (long p = 0, end; p < pages; p = end + 1) {
            end = p;
            if (!(in[p] & MINCORE_INCORE)) continue;
            for (long q = p + 1; q < pages && q - end <= NEAR; q++) if (in[q] & MINCORE_INCORE) end = q;
            if (!told++) printf("%s\n", path);
            printf("%ld %ld\n", p * (PAGE / 1024), (end - p + 1) * (PAGE / 1024));
        }
    }
    if (at != MAP_FAILED) munmap(at, (size_t)size);
    if (fd >= 0) close(fd);
}

static int list_all(void) {
    char *const root[] = {"/", NULL};
    FTS *all = fts_open(root, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, NULL);
    for (FTSENT *e; all && (e = fts_read(all));)
        if (e->fts_info == FTS_F && !strchr(e->fts_path, '\n')) list(e->fts_path[1] == '/' ? e->fts_path + 1 : e->fts_path, e->fts_statp->st_size);
    return !all || fflush(stdout) || ferror(stdout);
}

static struct { int file; long at, size; } parts[PARTS];
static const char *files[FILES];
static _Atomic int opened[FILES], next; /* a file's descriptor + 1, -1 when it can't be read */
static _Atomic long total;
static int count, file_count;

static int descriptor(int file) {
    int fd = opened[file];
    if (fd) return fd - 1;
    int mine = open(files[file], O_RDONLY), none = 0;
    if (atomic_compare_exchange_strong(&opened[file], &none, mine < 0 ? -1 : mine + 1)) return mine;
    if (mine >= 0) close(mine);
    return opened[file] - 1;
}

static void *reader(void *arg) {
    char *data = malloc(PIECE);
    for (int i; data && (i = next++) < count;) {
        ssize_t n = pread(descriptor(parts[i].file), data, (size_t)parts[i].size, parts[i].at);
        if (n > 0) total += n;
    }
    return arg;
}

static int read_all(size_t size) {
    struct timeval from, to;
    char *text = malloc(size + 1);
    size_t got = 0;
    gettimeofday(&from, NULL);
    for (ssize_t n; text && got < size && (n = read(0, text + got, size - got)) > 0;) got += (size_t)n;
    if (!text) return 1;
    text[got] = 0;
    for (char *line; (line = strsep(&text, "\n"));) {
        long at, length;
        if (*line == '/' && file_count < FILES) files[file_count++] = line;
        else if (file_count && sscanf(line, "%ld %ld", &at, &length) == 2)
            for (at *= 1024, length *= 1024; length > 0 && count < PARTS; at += PIECE, length -= PIECE)
                parts[count].file = file_count - 1, parts[count].at = at, parts[count++].size = length < PIECE ? length : PIECE;
    }
    pthread_t t[READERS];
    for (int i = 0; i < READERS; i++) if (pthread_create(&t[i], NULL, reader, NULL)) return 1;
    for (int i = 0; i < READERS; i++) pthread_join(t[i], NULL);
    gettimeofday(&to, NULL);
    printf("%ld MB of %d files read ahead in %ld ms", total >> 20, file_count, (to.tv_sec - from.tv_sec) * 1000 + (to.tv_usec - from.tv_usec) / 1000);
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "list")) return list_all();
    if (argc == 3 && !strcmp(argv[1], "read")) return read_all(strtoul(argv[2], NULL, 10));
    return 64;
}

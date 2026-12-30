#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Single files out of Apple's full system, without fetching or opening the whole of it. Two layers: the encrypted archive (AEA), whose segments of 1 MB can be read one by one,
 * and the APFS volume inside. Both read through a function, so the first can sit on a download and the second on the first. */
typedef bool (*piece_reader)(void *ctx, uint64_t at, void *to, size_t n);

typedef struct sealed sealed;
/* START is the archive's beginning, of which sealed_head() says how much is needed. KEY is the one that Apple gives out for it. */
size_t sealed_head(const uint8_t start[12]);
sealed *sealed_open(piece_reader read, void *ctx, const uint8_t key[32]);
bool sealed_read(void *sealed, uint64_t at, void *to, size_t n);
void sealed_close(sealed *s);

typedef struct volume volume;
volume *volume_open(piece_reader read, void *ctx);
/* Copies a file, a link or a folder with all below it to TO, with its mode. Returns the number of files, or -1. */
long volume_copy(volume *v, const char *path, const char *to);
/* One file of the volume that isn't compressed, for reading only parts of it. Closed before the volume. */
typedef struct volume_file volume_file;
volume_file *volume_file_open(volume *v, const char *path);
bool volume_file_read(void *file, uint64_t at, void *to, size_t n);
void volume_file_close(volume_file *f);
void volume_close(volume *v);

/* From the system or, for tests, from elsewhere. Returns the size. */
extern size_t (*piece_lzfse)(uint8_t *to, size_t size, const uint8_t *from, size_t n);
extern size_t (*piece_zlib)(uint8_t *to, size_t size, const uint8_t *from, size_t n);

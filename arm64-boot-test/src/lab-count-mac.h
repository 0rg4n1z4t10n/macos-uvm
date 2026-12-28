#ifndef LAB_COUNT_MAC_H
#define LAB_COUNT_MAC_H
#include <stdint.h>
/* A file's clone id, the bytes that only it holds, and how many copies share its blocks. 0, or -1 where macOS doesn't say. */
int count_ask(const char *path, uint64_t *clone, long long *own, uint32_t *copies);
/* What the files of FOLDER take on the disk, in bytes. */
long long count_folder(const char *folder);
#endif

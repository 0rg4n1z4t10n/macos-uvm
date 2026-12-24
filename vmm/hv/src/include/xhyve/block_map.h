#pragma once
#include <stdint.h>
#include <sys/types.h>
#include <sys/uio.h>

/* A read-only disk whose blocks lie in files of the host (vmm/hostbase/hostfs.h). */
struct block_map;

int block_map_is(const char *path);
/* The map in the file FD, or NULL with *BAD set if it is a broken one. The size of the disk goes to *SIZE. */
struct block_map *block_map_open(int fd, off_t *size, int *bad);
ssize_t block_map_preadv(struct block_map *map, const struct iovec *iov, int iovcnt, off_t offset);
void block_map_close(struct block_map *map);

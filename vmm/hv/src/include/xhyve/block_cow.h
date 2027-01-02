#pragma once
#include <sys/types.h>
#include <sys/uio.h>

/* What a VM writes to a disk that itself is never written to, in a file of its own that is there for the next start, too. */
struct block_cow;

typedef ssize_t block_cow_read(void *disk, const struct iovec *iov, int iovcnt, off_t offset);

/* flock() that waits for some seconds. -1 with errno set. */
int block_lock(const char *path, int fd, int how);

/* BASE is the file that the disk is in. If that has changed, what was written before is dropped. NULL with errno set. */
struct block_cow *block_cow_open(const char *path, int base, off_t size, block_cow_read *read, void *disk);
ssize_t block_cow_preadv(struct block_cow *cow, const struct iovec *iov, int iovcnt, off_t offset);
ssize_t block_cow_pwritev(struct block_cow *cow, const struct iovec *iov, int iovcnt, off_t offset);
/* 0 or an error number */
int block_cow_flush(struct block_cow *cow);
void block_cow_close(struct block_cow *cow);
/* The file with the writes. */
int block_cow_fd(const struct block_cow *cow);

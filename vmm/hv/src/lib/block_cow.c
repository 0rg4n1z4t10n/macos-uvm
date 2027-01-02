/*
 * The file holds the written pages at their place on the disk, then a bit for each page that says whether it's there, and at the
 * end which disk it belongs to. It is as large as the disk, but takes only the space of what was written.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>
#include <xhyve/block_cow.h>

#define PAGE 4096u

/* In ms: a VMM that was killed still has its files for a while when it no longer shows as a process. */
#ifndef LOCK_WAIT
#define LOCK_WAIT 5000
#endif

struct belongs {
	char magic[8];
	uint64_t size, base_size, base_mtime;
};

struct block_cow {
	int fd;                 /* used by one thread; macOS before 11 has no preadv() */
	uint64_t size, pages;
	uint8_t *there;
	bool any;
	block_cow_read *read;
	void *disk;
};

static bool
all(ssize_t (*io)(int, void *, size_t, off_t), int fd, void *p, size_t len, uint64_t at)
{
	for (ssize_t n; len > 0; p = (char *)p + n, len -= (size_t)n, at += (uint64_t)n) {
		n = io(fd, p, len, (off_t)at);
		if (n < 0 && errno == EINTR)
			n = 0;
		else if (n <= 0) {
			errno = n < 0 ? errno : EIO;
			return (false);
		}
	}
	return (true);
}

static ssize_t
write_from(int fd, void *p, size_t len, off_t at)
{
	return (pwrite(fd, p, len, at));
}

static bool
there(const struct block_cow *c, uint64_t page)
{
	return ((c->there[page / 8] >> page % 8 & 1) != 0);
}

int
block_lock(const char *path, int fd, int how)
{
	enum { STEP = 5 };
	int waited = 0;

	while (flock(fd, how | LOCK_NB) != 0) {
		if (errno != EWOULDBLOCK || waited >= LOCK_WAIT)
			return (-1);
		usleep(STEP * 1000);
		waited += STEP;
	}
	if (waited > 0)
		fprintf(stderr, "%s: another process had it for %d ms\r\n", path, waited);
	return (0);
}

struct block_cow *
block_cow_open(const char *path, int base, off_t size, block_cow_read *read, void *disk)
{
	struct belongs want = { "UVMCOW1", (uint64_t)size, 0, 0 }, have;
	struct block_cow *c = calloc(1, sizeof(*c));
	struct stat st, own;
	size_t bytes;

	if (c == NULL)
		return (NULL);
	c->size = (uint64_t)size;
	c->pages = (c->size + PAGE - 1) / PAGE;
	c->read = read;
	c->disk = disk;
	bytes = (size_t)(c->pages + 7) / 8;
	c->there = calloc(1, bytes);
	c->fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	if (c->there == NULL || c->fd < 0 || block_lock(path, c->fd, LOCK_EX) != 0 || fstat(base, &st) != 0 || fstat(c->fd, &own) != 0)
		goto err;
	want.base_size = (uint64_t)st.st_size;
#ifdef __APPLE__
	want.base_mtime = (uint64_t)st.st_mtimespec.tv_sec * 1000000000u + (uint64_t)st.st_mtimespec.tv_nsec;
#else
	want.base_mtime = (uint64_t)st.st_mtim.tv_sec * 1000000000u + (uint64_t)st.st_mtim.tv_nsec;
#endif
	if ((uint64_t)own.st_size == c->pages * PAGE + bytes + sizeof(want) &&
	    all(pread, c->fd, &have, sizeof(have), c->pages * PAGE + bytes) && memcmp(&want, &have, sizeof(want)) == 0) {
		if (!all(pread, c->fd, c->there, bytes, c->pages * PAGE))
			goto err;
		c->any = true;
		return (c);
	}
	if (own.st_size != 0)
		fprintf(stderr, "%s: belongs to another disk, starting anew\r\n", path);
	if (ftruncate(c->fd, 0) != 0 || ftruncate(c->fd, (off_t)(c->pages * PAGE + bytes)) != 0 ||
	    !all(write_from, c->fd, &want, sizeof(want), c->pages * PAGE + bytes))
		goto err;
	return (c);
err:
	bytes = (size_t)errno;
	block_cow_close(c);
	errno = (int)bytes;
	return (NULL);
}

int block_cow_fd(const struct block_cow *c) { return (c->fd); }

void
block_cow_close(struct block_cow *c)
{
	if (c->fd >= 0)
		close(c->fd);
	free(c->there);
	free(c);
}

int
block_cow_flush(struct block_cow *c)
{
	return (fsync(c->fd) == 0 ? 0 : errno);
}

static uint64_t
length(const struct iovec *iov, int iovcnt)
{
	uint64_t n = 0;

	for (int i = 0; i < iovcnt; i++)
		n += iov[i].iov_len;
	return (n);
}

/* From PAGE on, how many of the COUNT pages are where the first one is */
static uint64_t
alike(const struct block_cow *c, uint64_t page, uint64_t count)
{
	bool first = there(c, page);
	uint64_t n = 1;

	while (n < count && there(c, page + n) == first)
		n++;
	return (n);
}

ssize_t
block_cow_preadv(struct block_cow *c, const struct iovec *iov, int iovcnt, off_t offset)
{
	uint64_t at = (uint64_t)offset, whole = length(iov, iovcnt), first = at / PAGE;

	if (!c->any || whole == 0)
		return (c->read(c->disk, iov, iovcnt, offset));
	if (at < c->size && whole <= c->size - at) {
		uint64_t count = (at + whole - 1) / PAGE - first + 1;

		if (alike(c, first, count) == count) {
			if (!there(c, first))
				return (c->read(c->disk, iov, iovcnt, offset));
			ssize_t got = lseek(c->fd, offset, SEEK_SET) == offset ? readv(c->fd, iov, iovcnt) : -1;

			if (got == (ssize_t)whole)
				return (got);
		}
	}
	for (int i = 0; i < iovcnt; i++)
		for (size_t done = 0, n; done < iov[i].iov_len; done += n, at += n) {
			uint8_t *to = (uint8_t *)iov[i].iov_base + done;
			uint64_t page = at / PAGE;

			if (at >= c->size)
				return ((ssize_t)(at - (uint64_t)offset));
			n = MIN(iov[i].iov_len - done, c->size - at);
			n = MIN(n, (page + alike(c, page, (at + n - 1) / PAGE - page + 1)) * PAGE - at);
			if (there(c, page)) {
				if (!all(pread, c->fd, to, n, at))
					return (-1);
			} else {
				struct iovec one = { to, n };
				ssize_t got = c->read(c->disk, &one, 1, (off_t)at);

				if (got != (ssize_t)n) {
					errno = got < 0 ? errno : EIO;
					return (-1);
				}
			}
		}
	return ((ssize_t)(at - (uint64_t)offset));
}

static bool
mark(struct block_cow *c, uint64_t page, uint64_t count)
{
	uint64_t first = page / 8;
	bool new = false;

	for (uint64_t p = page; p < page + count; p++)
		if (!there(c, p)) {
			c->there[p / 8] |= (uint8_t)(1u << p % 8);
			new = true;
		}
	c->any = true;
	return (!new || all(write_from, c->fd, c->there + first, (page + count - 1) / 8 - first + 1, c->pages * PAGE + first));
}

ssize_t
block_cow_pwritev(struct block_cow *c, const struct iovec *iov, int iovcnt, off_t offset)
{
	uint64_t at = (uint64_t)offset, all_of_it = length(iov, iovcnt);

	/* A guest's request is mostly of whole pages, each in a piece of memory of its own. */
	if (at % PAGE == 0 && all_of_it % PAGE == 0 && all_of_it > 0 && at < c->size && all_of_it <= c->size - at &&
	    lseek(c->fd, offset, SEEK_SET) == offset && writev(c->fd, iov, iovcnt) == (ssize_t)all_of_it)
		return (mark(c, at / PAGE, all_of_it / PAGE) ? (ssize_t)all_of_it : -1);
	for (int i = 0; i < iovcnt; i++)
		for (size_t done = 0, n; done < iov[i].iov_len; done += n, at += n) {
			uint8_t *from = (uint8_t *)iov[i].iov_base + done, whole[PAGE] = { 0 };
			uint64_t page = at / PAGE;
			size_t left = iov[i].iov_len - done, in = at % PAGE;

			if (at >= c->size || left > c->size - at) {
				errno = EINVAL;
				return (-1);
			}
			if (in == 0 && left >= PAGE) {
				n = left / PAGE * PAGE;
				if (!all(write_from, c->fd, from, n, at) || !mark(c, page, n / PAGE))
					return (-1);
				continue;
			}
			n = MIN(left, PAGE - in);
			if (there(c, page)) {
				if (!all(write_from, c->fd, from, n, at))
					return (-1);
				continue;
			}
			struct iovec one = { whole, MIN(PAGE, c->size - page * PAGE) };
			ssize_t got = c->read(c->disk, &one, 1, (off_t)(page * PAGE));

			if (got != (ssize_t)one.iov_len) {
				errno = got < 0 ? errno : EIO;
				return (-1);
			}
			memcpy(whole + in, from, n);
			if (!all(write_from, c->fd, whole, PAGE, page * PAGE) || !mark(c, page, 1))
				return (-1);
		}
	return ((ssize_t)(at - (uint64_t)offset));
}

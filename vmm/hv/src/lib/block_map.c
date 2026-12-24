/*
 * A disk made by vmm/hostbase/hostfs.c: its folders and names come from the map file, the contents
 * of its files from the host's own files, which are opened when the guest first reads them.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/block_map.h>
#include "../../../hostbase/hostfs.h"

#define MAX_OPEN 200

#ifdef __APPLE__
#define MTIME_NS(st) ((uint64_t)(st).st_mtimespec.tv_sec * 1000000000u + (uint64_t)(st).st_mtimespec.tv_nsec)
#else
#define MTIME_NS(st) ((uint64_t)(st).st_mtim.tv_sec * 1000000000u + (uint64_t)(st).st_mtim.tv_nsec)
#endif

struct block_map {
	struct map_header h;
	struct map_run *runs;
	struct map_file *files;
	char *names;
	int fd;
	int *fds;			/* by file: -1 closed, -2 not usable */
	uint32_t opened[MAX_OPEN];	/* the files that are open, the oldest at NEXT */
	unsigned next;
};

static void *
load(int fd, uint64_t at, uint64_t count, size_t size, uint64_t end)
{
	void *p;

	if (at > end || count > (end - at) / size || (p = malloc(count * size + 1)) == NULL)
		return (NULL);
	for (uint64_t got = 0; got < count * size;) {
		ssize_t n = pread(fd, (char *)p + got, count * size - got, (off_t)(at + got));
		if (n <= 0) {
			free(p);
			return (NULL);
		}
		got += (uint64_t)n;
	}
	return (p);
}

static bool
sound(const struct block_map *m, uint64_t end)
{
	uint64_t last = 0;

	if (m->h.nfiles >= UINT32_MAX || m->h.disk > INT64_MAX || m->h.disk % 512 != 0 ||
	    (m->h.names_len != 0 && m->names[m->h.names_len - 1] != 0))
		return (false);
	for (uint64_t i = 0; i < m->h.nfiles; i++)
		if (m->files[i].name >= m->h.names_len)
			return (false);
	for (uint64_t i = 0; i < m->h.nruns; i++) {
		const struct map_run *r = &m->runs[i];
		if (r->disk < last || r->len == 0 || r->len > m->h.disk || r->disk > m->h.disk - r->len || r->file > m->h.nfiles)
			return (false);
		uint64_t size = r->file == 0 ? end : m->files[r->file - 1].size;
		if (r->len > size || r->where > size - r->len)
			return (false);
		last = r->disk + r->len;
	}
	return (true);
}

int
block_map_is(const char *path)
{
	char magic[sizeof(((struct map_header *)0)->magic)];
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	int is = fd >= 0 && pread(fd, magic, sizeof(magic), 0) == sizeof(magic) && memcmp(magic, MAP_MAGIC, sizeof(magic)) == 0;

	if (fd >= 0)
		close(fd);
	return (is);
}

struct block_map *
block_map_open(int fd, off_t *size, int *bad)
{
	struct block_map *m;
	struct stat st;

	*bad = 0;
	if ((m = calloc(1, sizeof(*m))) == NULL)
		return (NULL);
	if (fstat(fd, &st) < 0 || !S_ISREG(st.st_mode) || pread(fd, &m->h, sizeof(m->h), 0) != sizeof(m->h) ||
	    memcmp(m->h.magic, MAP_MAGIC, sizeof(m->h.magic)) != 0) {
		free(m);
		return (NULL);
	}
	uint64_t end = (uint64_t)st.st_size;
	m->fd = fd;
	m->runs = load(fd, m->h.runs_at, m->h.nruns, sizeof(*m->runs), end);
	m->files = load(fd, m->h.files_at, m->h.nfiles, sizeof(*m->files), end);
	m->names = load(fd, m->h.names_at, m->h.names_len, 1, end);
	if (m->runs != NULL && m->files != NULL && m->names != NULL && sound(m, end) &&
	    (m->fds = malloc((m->h.nfiles + 1) * sizeof(*m->fds))) != NULL) {
		for (uint64_t i = 0; i < m->h.nfiles; i++)
			m->fds[i] = -1;
		*size = (off_t)m->h.disk;
		return (m);
	}
	fprintf(stderr, "the map of host files is broken\n");
	*bad = 1;
	block_map_close(m);
	return (NULL);
}

void
block_map_close(struct block_map *m)
{
	for (uint64_t i = 0; m->fds != NULL && i < m->h.nfiles; i++)
		if (m->fds[i] >= 0)
			close(m->fds[i]);
	free(m->fds);
	free(m->names);
	free(m->files);
	free(m->runs);
	free(m);
}

static int
file_fd(struct block_map *m, uint32_t file)
{
	const struct map_file *f = &m->files[file - 1];
	int *fd = &m->fds[file - 1];
	struct stat st;

	if (*fd >= 0 || *fd == -2)
		return (*fd);
	uint32_t *slot = &m->opened[m->next];
	if (*slot != 0) {
		close(m->fds[*slot - 1]);
		m->fds[*slot - 1] = -1;
		*slot = 0;
	}
	*fd = open(m->names + f->name, O_RDONLY | O_CLOEXEC);
	if (*fd < 0 || fstat(*fd, &st) < 0 || (uint64_t)st.st_size != f->size || MTIME_NS(st) != f->mtime) {
		fprintf(stderr, "%s: %s\n", m->names + f->name, *fd < 0 ? strerror(errno) : "changed since the map was made");
		if (*fd >= 0)
			close(*fd);
		return (*fd = -2);
	}
	*slot = file;
	m->next = (m->next + 1) % MAX_OPEN;
	return (*fd);
}

/* The first run that ends after OFFSET. */
static uint64_t
run_at(const struct block_map *m, uint64_t offset)
{
	uint64_t low = 0, high = m->h.nruns;

	while (low < high) {
		uint64_t mid = (low + high) / 2;
		if (m->runs[mid].disk + m->runs[mid].len <= offset)
			low = mid + 1;
		else
			high = mid;
	}
	return (low);
}

ssize_t
block_map_preadv(struct block_map *m, const struct iovec *iov, int iovcnt, off_t offset)
{
	uint64_t at = (uint64_t)offset, i = run_at(m, at);
	ssize_t total = 0;

	for (int v = 0; v < iovcnt; v++) {
		char *to = iov[v].iov_base;
		for (size_t left = iov[v].iov_len, n; left > 0; left -= n, to += n, at += n, total += (ssize_t)n) {
			while (i < m->h.nruns && m->runs[i].disk + m->runs[i].len <= at)
				i++;
			const struct map_run *r = i < m->h.nruns ? &m->runs[i] : NULL;
			n = left;
			if (r == NULL || r->disk > at) {
				if (r != NULL && r->disk - at < n)
					n = r->disk - at;
				memset(to, 0, n);
				continue;
			}
			if (r->disk + r->len - at < n)
				n = r->disk + r->len - at;
			int fd = r->file == 0 ? m->fd : file_fd(m, r->file);
			ssize_t got = fd < 0 ? -1 : pread(fd, to, n, (off_t)(r->where + (at - r->disk)));
			if (got <= 0) {
				errno = EIO;
				return (-1);
			}
			n = (size_t)got;
		}
	}
	return (total);
}

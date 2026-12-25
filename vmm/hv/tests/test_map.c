/*
 * block_map.c on a made-up map, against the disk it stands for.
 */
#include "check.h"
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <string.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/block_cow.h>
#include <xhyve/block_map.h>
#include "../../hostbase/hostfs.h"

enum { FILES = 500, DISK = 8 << 20, LEN = 40 << 10 };
static char dir[] = "/tmp/test-map-XXXXXX", map_path[64];
static uint8_t disk[DISK];
static struct map_header h = { MAP_MAGIC, DISK, 0, 0, FILES, 0, 0, 0 };
static struct map_run runs[4 * FILES];
static struct map_file files[FILES];
static char names[FILES * 64], own[FILES * 300];

static void
put(int fd, const void *p, size_t len, uint64_t at)
{
	CHECK(pwrite(fd, p, len, (off_t)at) == (ssize_t)len);
}

static void
write_map(void)
{
	int fd = open(map_path, O_RDWR | O_CREAT | O_TRUNC, 0600);

	h.runs_at = sizeof(h) + sizeof(own);
	h.files_at = h.runs_at + sizeof(runs);
	h.names_at = h.files_at + sizeof(files);
	put(fd, &h, sizeof(h), 0);
	put(fd, own, sizeof(own), sizeof(h));
	put(fd, runs, sizeof(runs), h.runs_at);
	put(fd, files, sizeof(files), h.files_at);
	put(fd, names, sizeof(names), h.names_at);
	close(fd);
}

static void
make(void)
{
	uint64_t at = 0, used = 0;

	CHECK(mkdtemp(dir) != NULL);
	snprintf(map_path, sizeof(map_path), "%s/map", dir);
	for (int i = 0; i < FILES; i++) {
		size_t len = 1 + (size_t)rand() % 12000, mine = (size_t)rand() % 300;
		uint8_t data[12001];
		struct stat st;
		char *name = names + h.names_len;

		at += (uint64_t)(rand() % 3) * 512;
		if (mine != 0) {
			for (size_t k = 0; k < mine; k++)
				disk[at + k] = (uint8_t)(own[used + k] = (char)rand());
			runs[h.nruns++] = (struct map_run){ at, mine, sizeof(h) + used, 0, 0 };
			at += mine;
			used += mine;
		}
		for (size_t k = 0; k < len; k++)
			data[k] = (uint8_t)rand();
		snprintf(name, 64, "%s/%d", dir, i);
		int fd = open(name, O_WRONLY | O_CREAT | O_EXCL, 0600);
		put(fd, data, len, 0);
		CHECK(fstat(fd, &st) == 0);
		close(fd);
		files[i] = (struct map_file){ h.names_len, len, (uint64_t)st.st_mtim.tv_sec * 1000000000u + (uint64_t)st.st_mtim.tv_nsec, 0 };
		h.names_len += strlen(name) + 1;
		size_t from = (size_t)rand() % len;
		memcpy(disk + at, data + from, len - from);
		runs[h.nruns++] = (struct map_run){ at, len - from, from, (uint32_t)i + 1, 0 };
		at += len - from;
	}
	CHECK(at < DISK);
	write_map();
}

static struct block_map *
start(int *fd, int *bad)
{
	off_t size = 0;
	struct block_map *m;

	*fd = open(map_path, O_RDONLY);
	m = block_map_open(*fd, &size, bad);
	CHECK(m == NULL || (size == DISK && !*bad));
	return (m);
}

static void
test_reads(void)
{
	static uint8_t buf[LEN];
	int fd, bad;
	struct block_map *m = start(&fd, &bad);

	CHECK(m != NULL);
	for (int round = 0; round < 20000; round++) {
		size_t len = 1 + (size_t)rand() % LEN, cut = (size_t)rand() % len, cut2 = cut + (size_t)rand() % (len - cut);
		uint64_t at = (uint64_t)rand() % (DISK - len + 1);
		struct iovec iov[3] = { { buf, cut }, { buf + cut, cut2 - cut }, { buf + cut2, len - cut2 } };

		memset(buf, 0x55, len);
		CHECK(block_map_preadv(m, iov, 3, (off_t)at) == (ssize_t)len);
		CHECK(memcmp(buf, disk + at, len) == 0);
	}
	block_map_close(m);
	close(fd);
}

static ssize_t
read_map(void *map, const struct iovec *iov, int iovcnt, off_t offset)
{
	return (block_map_preadv(map, iov, iovcnt, offset));
}

/* What was written is there, also for the next start, and the map as before. */
static void
test_writes(void)
{
	static uint8_t now[DISK], buf[LEN];
	char path[80];
	struct stat before, after;
	int fd, bad;
	struct block_map *m = start(&fd, &bad);
	struct block_cow *c;

	snprintf(path, sizeof(path), "%s/writes", dir);
	memcpy(now, disk, DISK);
	CHECK(stat(map_path, &before) == 0 && (c = block_cow_open(path, fd, DISK, read_map, m)) != NULL);
	CHECK(block_cow_open(path, fd, DISK, read_map, m) == NULL && errno == EWOULDBLOCK);
	for (int round = 0; round < 20000; round++) {
		size_t len = 1 + (size_t)rand() % LEN, cut = (size_t)rand() % len;
		uint64_t at = (uint64_t)rand() % (DISK - len + 1);

		if (rand() % 4 != 0) {
			len = MIN((len + 511) & ~511ul, LEN);
			at = MIN(at, DISK - LEN) & ~511ul;
			cut &= ~511ul;
			if (len >= 4096 && rand() % 2 == 0) {
				len &= ~4095ul;
				at &= ~4095ul;
				cut = MIN(cut, len);
			}
		}
		struct iovec iov[2] = { { buf, cut }, { buf + cut, len - cut } };
		if (round < 300 ? round % 10 == 9 : rand() % 8 == 0 && round < 10000) {
			for (size_t i = 0; i < len; i++)
				now[at + i] = buf[i] = (uint8_t)rand();
			CHECK(block_cow_pwritev(c, iov, 2, (off_t)at) == (ssize_t)len);
		} else {
			memset(buf, 0x55, len);
			CHECK(block_cow_preadv(c, iov, 2, (off_t)at) == (ssize_t)len && memcmp(buf, now + at, len) == 0);
		}
		if (round % 4000 == 200) {
			CHECK(block_cow_flush(c) == 0);
			block_cow_close(c);
			CHECK((c = block_cow_open(path, fd, DISK, read_map, m)) != NULL);
		}
	}
	block_cow_close(c);
	CHECK(stat(map_path, &after) == 0 && after.st_mtime == before.st_mtime && after.st_size == before.st_size);

	/* Another map: nothing of the old one's may show. */
	CHECK(utimensat(AT_FDCWD, map_path, (struct timespec[2]){ { 1, 0 }, { 1, 0 } }, 0) == 0);
	CHECK((c = block_cow_open(path, fd, DISK, read_map, m)) != NULL);
	for (uint64_t at = 0; at < DISK; at += LEN) {
		struct iovec one = { buf, MIN(LEN, DISK - at) };
		CHECK(block_cow_preadv(c, &one, 1, (off_t)at) == (ssize_t)one.iov_len && memcmp(buf, disk + at, one.iov_len) == 0);
	}
	struct iovec beyond = { buf, 512 };
	CHECK(block_cow_pwritev(c, &beyond, 1, DISK - 256) == -1 && errno == EINVAL);
	block_cow_close(c);
	block_map_close(m);
	close(fd);
	CHECK(unlink(path) == 0);
}

static void
test_changed_file(void)
{
	uint8_t byte;
	struct iovec one = { &byte, 1 };
	int fd, bad, i = 0;
	struct block_map *m = start(&fd, &bad);

	while (runs[i].file != 7)
		i++;
	CHECK(truncate(names + files[6].name, 0) == 0);
	CHECK(block_map_preadv(m, &one, 1, (off_t)runs[i].disk) == -1 && errno == EIO);
	CHECK(block_map_preadv(m, &one, 1, (off_t)runs[i].disk) == -1 && errno == EIO);
	CHECK(block_map_preadv(m, &one, 1, (off_t)(runs[i].disk + runs[i].len)) == 1);
	block_map_close(m);
	close(fd);
}

static void
test_broken(void)
{
	int fd, bad;

#define BROKEN(what, value) do { \
	__typeof__(what) was = what; \
	what = (value); write_map(); what = was; \
	CHECK(start(&fd, &bad) == NULL && bad); close(fd); } while (0)
	BROKEN(h.nruns, UINT64_MAX / 32);
	BROKEN(h.nfiles, UINT64_MAX);
	BROKEN(h.names_len, h.names_len - 1);
	BROKEN(h.disk, runs[h.nruns - 1].disk);
	BROKEN(h.disk, UINT64_MAX & ~511ull);
	BROKEN(runs[3].disk, 0);
	BROKEN(runs[3].len, UINT64_MAX);
	BROKEN(runs[5].len, 0);
	BROKEN(runs[5].file, FILES + 1);
	BROKEN(runs[5].where, UINT64_MAX);
	BROKEN(files[9].name, h.names_len);
	h.magic[0] = 'X';
	write_map();
	CHECK(start(&fd, &bad) == NULL && !bad);
	close(fd);
}

int
main(void)
{
	char cmd[64];

	CHECK(freopen("/dev/null", "w", stderr) != NULL);
	alarm(120);
	RUN(make());
	RUN(test_reads());
	RUN(test_writes());
	RUN(test_changed_file());
	RUN(test_broken());
	snprintf(cmd, sizeof(cmd), "rm -r %s", dir);
	return (system(cmd));
}

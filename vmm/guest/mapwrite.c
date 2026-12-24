/*
 * Test tool, not part of uvm-init: a file is written, read ahead and dropped from memory while others map it.
 *   mapwrite FILE [SECONDS]
 * For kernels that map a file without waiting for reads of it (vm_object_copy_delayed_paging_wait_disable).
 * Every 8 bytes of the file say which page they belong to and which round wrote them. A mapping may show an old or a
 * new round, also within a page, but never anything else; a page changed in a mapping keeps that change and doesn't
 * reach the file; after a round, a new mapping and a read show that round everywhere.
 */
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

enum { PAGE = 4096, PAGES = 8192, WORDS = PAGE / 8, MAPPERS = 3 };
static const char *path;
static _Atomic uint64_t begun, done, mappings, slowest_us;
static _Atomic int stop, wrong;

static uint64_t word(uint64_t page, uint64_t round) { return (page + 1) << 32 | round; }

static uint64_t now_us(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * 1000000 + (uint64_t)t.tv_nsec / 1000;
}

static void check(const char *how, const uint64_t *p, uint64_t page, uint64_t from, uint64_t to)
{
	for (int i = 0; i < WORDS; i++)
		if (p[i] < word(page, from) || p[i] > word(page, to)) {
			if (wrong++ < 10)
				printf("%s, page %llu, word %d: %llx, not from round %llu to %llu\n", how, (unsigned long long)page, i,
				    (unsigned long long)p[i], (unsigned long long)from, (unsigned long long)to);
			return;
		}
}

static void *mapper(void *arg)
{
	unsigned seed = (unsigned)(uintptr_t)arg;
	int fd = open(path, O_RDONLY);
	while (!stop) {
		uint64_t page = (uint64_t)rand_r(&seed) % (PAGES - 8), from = done, t = now_us();
		uint64_t *p = mmap(NULL, 8 * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, (off_t)(page * PAGE));
		t = now_us() - t;
		if (p == MAP_FAILED) {
			perror("mmap");
			wrong++;
			break;
		}
		if (t > slowest_us)
			slowest_us = t;
		p[3 * WORDS + 5] = 42;
		for (uint64_t n = 0; n < 8; n++)
			if (n != 3)
				check("mapping", p + n * WORDS, page + n, from, begun);
		if (p[3 * WORDS + 5] != 42 && wrong++ < 10)
			printf("page %llu lost its change\n", (unsigned long long)page + 3);
		munmap(p, 8 * PAGE);
		mappings++;
	}
	close(fd);
	return NULL;
}

int main(int argc, char **argv)
{
	static uint64_t buf[16 * WORDS];
	pthread_t threads[MAPPERS];
	path = argv[1];
	uint64_t end = now_us() + 1000000ull * (argc > 2 ? strtoull(argv[2], NULL, 10) : 10);
	int fd = argc > 1 ? open(path, O_RDWR | O_CREAT | O_TRUNC, 0600) : -1;
	if (fd < 0) {
		perror("mapwrite");
		return 1;
	}
	for (uint64_t round = 1; now_us() < end && !wrong; round++) {
		begun = round;
		for (uint64_t page = 0; page < PAGES; page += 16) {
			for (uint64_t i = 0; i < 16 * WORDS; i++)
				buf[i] = word(page + i / WORDS, round);
			if (pwrite(fd, buf, sizeof buf, (off_t)(page * PAGE)) != sizeof buf) {
				perror("write");
				return 1;
			}
		}
		done = round;
		if (round == 1)
			for (uintptr_t i = 0; i < MAPPERS; i++)
				pthread_create(&threads[i], NULL, mapper, (void *)(i + 1));
		uint64_t *all = mmap(NULL, PAGES * PAGE, PROT_READ, MAP_SHARED, fd, 0);
		if (all == MAP_FAILED)
			return 1;
		fsync(fd);
		msync(all, PAGES * PAGE, MS_INVALIDATE);
#ifdef F_RDADVISE
		struct radvisory ahead = {0, PAGES * PAGE};
		fcntl(fd, F_RDADVISE, &ahead);
#endif
		uint64_t *copy = mmap(NULL, PAGES * PAGE, PROT_READ, MAP_PRIVATE, fd, 0);
		for (uint64_t page = 0; page < PAGES; page++) {
			check("shared", all + page * WORDS, page, round, round);
			check("private", copy + page * WORDS, page, round, round);
			if (pread(fd, buf, PAGE, (off_t)(page * PAGE)) == PAGE)
				check("read", buf, page, round, round);
		}
		munmap(copy, PAGES * PAGE);
		munmap(all, PAGES * PAGE);
	}
	stop = 1;
	for (int i = 0; i < MAPPERS; i++)
		pthread_join(threads[i], NULL);
	unlink(path);
	printf("%llu rounds, %llu mappings, the slowest took %.1f ms, %d wrong\n", (unsigned long long)done, (unsigned long long)mappings,
	    (double)slowest_us / 1000, wrong);
	return wrong != 0;
}

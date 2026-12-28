/*
 * speed [ROUNDS [JOB...]]: a few small jobs, the best time of each in ns for one step. One source for the guest, Rosetta and the Mac itself.
 */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static const char *self;
static volatile uint64_t sink;

static uint64_t
now(void)
{
	return (clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
}

static uint32_t
next(uint32_t *x)
{
	*x ^= *x << 13, *x ^= *x >> 17, *x ^= *x << 5;
	return (*x);
}

/* SHA-256's rounds: rotations, additions and logic. A step is one block of 64 bytes. */
static void
integers(uint32_t n)
{
	static uint32_t k[64];
	uint32_t h[8] = { 1, 2, 3, 4, 5, 6, 7, 8 }, w[64], seed = 1;

	for (int i = 0; i < 64; i++)
		k[i] = next(&seed);
#define R(x, c) ((x) >> (c) | (x) << (32 - (c)))
	while (n--) {
		uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], z = h[7];
		for (int i = 0; i < 16; i++)
			w[i] = h[i & 7] + (uint32_t)i;
		for (int i = 16; i < 64; i++)
			w[i] = w[i - 16] + (R(w[i - 15], 7) ^ R(w[i - 15], 18) ^ w[i - 15] >> 3) + w[i - 7] +
			    (R(w[i - 2], 17) ^ R(w[i - 2], 19) ^ w[i - 2] >> 10);
		for (int i = 0; i < 64; i++) {
			uint32_t s = z + (R(e, 6) ^ R(e, 11) ^ R(e, 25)) + ((e & f) ^ (~e & g)) + k[i] + w[i];
			uint32_t t = (R(a, 2) ^ R(a, 13) ^ R(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
			z = g, g = f, f = e, e = d + s, d = c, c = b, b = a, a = s + t;
		}
		h[0] += a, h[1] += b, h[2] += c, h[3] += d, h[4] += e, h[5] += f, h[6] += g, h[7] += z;
	}
	sink += h[0];
}

/* A list of 16 MB in random order. A step follows one link. */
static void
chase(uint32_t n)
{
	enum { COUNT = 1 << 18 };
	static struct { uint32_t next, pad[15]; } *list;
	uint32_t at = 0, seed = 7;

	if (list == NULL) {
		list = malloc(sizeof(*list) * COUNT);
		for (uint32_t i = 0; i < COUNT; i++)
			list[i].next = i;
		for (uint32_t i = COUNT - 1; i > 0; i--) {
			uint32_t j = next(&seed) % i, t = list[i].next;
			list[i].next = list[j].next, list[j].next = t;
		}
	}
	while (n--)
		at = list[at].next;
	sink += at;
}

/* memcpy and memset from the system's library. A step is 1 MB of each. */
static void
copy(uint32_t n)
{
	static char *a, *b;

	if (a == NULL)
		a = malloc(1 << 20), b = malloc(1 << 20);
	while (n--) {
		memset(a, (int)n, 1 << 20);
		memcpy(b, a, 1 << 20);
		sink += (uint8_t)b[n & 0xfffff];
	}
}

/* Four floats at a time and doubles one by one. A step is one matrix times a vector and one planet's pull. */
typedef float four __attribute__((vector_size(16)));

static void
floats(uint32_t n)
{
	four m[4] = { { 0.1f, 0.7f, 0.1f, 0.1f }, { 0.2f, 0.1f, 0.6f, 0.1f }, { 0.5f, 0.1f, 0.2f, 0.2f }, { 0.2f, 0.1f, 0.1f, 0.6f } };
	four v = { 1, 2, 3, 4 };
	double x = 1, y = 0, u = 0, w = 1;

	while (n--) {
		four r = m[0] * __builtin_shufflevector(v, v, 0, 0, 0, 0) + m[1] * __builtin_shufflevector(v, v, 1, 1, 1, 1);
		v = r + m[2] * __builtin_shufflevector(v, v, 2, 2, 2, 2) + m[3] * __builtin_shufflevector(v, v, 3, 3, 3, 3);
		double r2 = x * x + y * y, p = 0.001 / (r2 * __builtin_sqrt(r2));
		u -= x * p, w -= y * p, x += u * 0.001, y += w * 0.001;
	}
	sink += (uint64_t)(v[0] + (float)x);
}

/* A small machine that runs a program of its own: a jump that can't be foreseen for each of its instructions. A step is one of them. */
static void
branches(uint32_t n)
{
	static uint8_t program[4096];
	uint32_t seed = 99, a = 1, b = 2, c = 3, at = 0;

	for (unsigned i = 0; i < sizeof(program); i++)
		program[i] = next(&seed) >> 7 & 7;
	while (n--) {
		switch (program[at++ & 4095]) {
		case 0: a += b; break;
		case 1: b ^= a << 3; break;
		case 2: if (a & 1) c++; else c += b; break;
		case 3: a = a * 33 + c; break;
		case 4: if (c > b) b -= a; break;
		case 5: c = c >> 1 | a << 31; break;
		case 6: if ((a ^ c) & 4) at += 3; break;
		case 7: b = (uint32_t)__builtin_popcount(a) + c; break;
		}
	}
	sink += a + b + c;
}

static int
by_value(const void *a, const void *b)
{
	uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;

	return (x < y ? -1 : x > y);
}

/* The library's sort with a function of ours, so many calls through a pointer. A step is one number of 100,000. */
static void
sorting(uint32_t n)
{
	static uint32_t list[100000];
	uint32_t seed = 5;

	for (uint32_t i = 0; i < n; i++)
		list[i % 100000] = next(&seed);
	qsort(list, n < 100000 ? n : 100000, 4, by_value);
	sink += list[7];
}

static void
syscalls(uint32_t n)
{
	while (n--)
		sink += (uint64_t)getppid();
}

/* A step is stat, open, read of 4 KB and close of this program's file. */
static void
files(uint32_t n)
{
	char page[4096];
	struct stat st;

	while (n--) {
		int fd = stat(self, &st) == 0 ? open(self, O_RDONLY) : -1;
		if (fd < 0 || read(fd, page, sizeof(page)) <= 0)
			perror(self), exit(1);
		close(fd);
	}
}

/* A step is 4 KB of new memory, touched and given back with 255 others. */
static void
pages(uint32_t n)
{
	size_t size = 4096, all = 256 * size;

	for (; n >= 256; n -= 256) {
		char *p = mmap(NULL, all, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
		if (p == MAP_FAILED)
			perror("mmap"), exit(1);
		for (size_t i = 0; i < all; i += size)
			p[i] = 1;
		munmap(p, all);
	}
}

static void *
echo(void *arg)
{
	int *fd = arg;
	char c;

	while (read(fd[0], &c, 1) == 1)
		write(fd[3], &c, 1);
	return (NULL);
}

/* A step sends a byte to another thread and waits for it to come back. */
static void
handoffs(uint32_t n)
{
	int fd[4];
	char c = 1;
	pthread_t other;

	pipe(fd), pipe(fd + 2);
	pthread_create(&other, NULL, echo, fd);
	while (n--)
		if (write(fd[1], &c, 1) != 1 || read(fd[2], &c, 1) != 1)
			perror("pipe"), exit(1);
	close(fd[1]);
	pthread_join(other, NULL);
	close(fd[0]), close(fd[2]), close(fd[3]);
}

/* A step is a copy of this process that ends at once. */
static void
forks(uint32_t n)
{
	int status;

	while (n--) {
		pid_t pid = fork();
		if (pid == 0)
			_exit(0);
		if (pid < 0 || waitpid(pid, &status, 0) != pid)
			perror("fork"), exit(1);
	}
}

/* A step starts this program anew, with the system's libraries, and waits for its end. */
static void
spawn(uint32_t n, const posix_spawnattr_t *how)
{
	char *argv[] = { (char *)(uintptr_t)self, "0", NULL };
	int status;

	while (n--) {
		pid_t pid;
		if ((errno = posix_spawn(&pid, self, NULL, how, argv, environ)) != 0 || waitpid(pid, &status, 0) != pid || status != 0)
			perror("spawn"), exit(1);
	}
}

static void
programs(uint32_t n)
{
	spawn(n, NULL);
}

/* The same with macOS's own way to turn random addresses off, the one that debuggers use. */
#define _POSIX_SPAWN_DISABLE_ASLR 0x0100
static void
fixed(uint32_t n)
{
	posix_spawnattr_t how;

	posix_spawnattr_init(&how);
	if ((errno = posix_spawnattr_setflags(&how, _POSIX_SPAWN_DISABLE_ASLR)) != 0)
		perror("fixed addresses"), exit(1);
	spawn(n, &how);
	posix_spawnattr_destroy(&how);
}

static const struct job {
	const char *name;
	void (*run)(uint32_t);
	uint32_t steps;
} jobs[] = {
	{ "integers", integers, 300000 },	{ "chase", chase, 4000000 },		{ "copy", copy, 1000 },
	{ "floats", floats, 10000000 },		{ "branches", branches, 20000000 },	{ "sorting", sorting, 100000 },
	{ "syscalls", syscalls, 200000 },	{ "files", files, 10000 },		{ "pages", pages, 25600 },
	{ "handoffs", handoffs, 10000 },	{ "forks", forks, 300 },		{ "programs", programs, 60 },
	{ "fixed", fixed, 60 },
};

int
main(int argc, char **argv)
{
	int rounds = argc > 1 ? atoi(argv[1]) : 3;

	self = argv[0];
	setvbuf(stdout, NULL, _IOLBF, 0);
	for (const struct job *j = jobs; rounds > 0 && j < jobs + sizeof(jobs) / sizeof(*jobs); j++) {
		uint64_t first = 0, best = UINT64_MAX;
		bool asked = argc < 3;
		for (int i = 2; i < argc; i++)
			asked |= strcmp(argv[i], j->name) == 0;
		if (!asked)
			continue;
		for (int i = 0; i < rounds; i++) {
			uint64_t began = now();
			j->run(j->steps);
			uint64_t took = now() - began;
			if (i == 0)
				first = took;
			if (took < best)
				best = took;
		}
		printf("SPEED %s %.2f %.2f\n", j->name, (double)best / j->steps, (double)first / j->steps);
	}
	return (0);
}

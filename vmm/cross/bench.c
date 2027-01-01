// The same small jobs on a real processor, in a VM and under a translator. Prints one line a job: name, time per unit in ns.
// As process 1 it switches the machine off when done.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define SLICE 400e6
#define noinline __attribute__((noinline))

static volatile uint64_t sink;
static uint32_t *chase;
static unsigned char *text, *copy;
enum { CHASE = 1 << 22, TEXT = 1 << 20 };

static double now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e9 + t.tv_nsec;
}

static uint32_t rol(uint32_t x, int n) { return x << n | x >> (32 - n); }

static void hash(long n) {
	uint32_t a = 1, b = 2, c = 3, d = 4;
	for (long i = 0; i < n; i++) {
		a += b; d = rol(d ^ a, 16);
		c += d; b = rol(b ^ c, 12);
		a += b; d = rol(d ^ a, 8);
		c += d; b = rol(b ^ c, 7);
	}
	sink = a ^ b ^ c ^ d;
}

static void load_random(long n) {
	uint32_t at = 0;
	for (long i = 0; i < n; i++) at = chase[at];
	sink = at;
}

static void bytes(long n) {
	uint32_t h = 0;
	for (long i = 0; i < n; i++) {
		unsigned char c = text[i & (TEXT - 1)];
		copy[h & (TEXT - 1)] = c;
		h = h * 31 + c;
	}
	sink = h;
}

static void copying(long n) {
	for (long i = 0; i < n; i++) memcpy(copy, text, 65536), sink = copy[i & 65535];
}

static noinline uint64_t fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }

static void calls(long n) {
	for (long i = 0; i < n; i++) sink = fib(20);
}

static uint64_t f0(uint64_t x) { return x + 1; }
static uint64_t f1(uint64_t x) { return x ^ 5; }
static uint64_t f2(uint64_t x) { return x * 3; }
static uint64_t f3(uint64_t x) { return x >> 1; }

static void jumps(long n) {
	static uint64_t (*volatile const table[4])(uint64_t) = {f0, f1, f2, f3};
	uint64_t x = 1;
	for (long i = 0; i < n; i++) x = table[(x ^ i) & 3](x);
	sink = x;
}

static void floats(long n) {
	double x = 1, y = 0, z = 0.5;
	for (long i = 0; i < n; i++) {
		double r = 1 / (1 + x * x + y * y);
		x += 0.01 * (y - z) * r; y += 0.01 * (z - x) * r; z += 0.01 * (x - y) * r;
	}
	sink = (uint64_t)(x * 1e6 + y + z);
}

static void vectors(long n) {
	typedef float v4 __attribute__((vector_size(16)));
	v4 a = {1, 2, 3, 4}, b = {0.5f, 0.25f, 0.125f, 1}, c = {0, 0, 0, 0};
	for (long i = 0; i < n; i++) {
		c = c * b + a;
		__asm__ volatile("" : : : "memory");
	}
	sink = (uint64_t)(c[0] + c[1] + c[2] + c[3]);
}

static void syscalls(long n) {
	for (long i = 0; i < n; i++) syscall(SYS_getppid);
}

static void faults(long n) {
	enum { PAGES = 1024 };
	for (long i = 0; i < n; i += PAGES) {
		char *p = mmap(0, PAGES * 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		madvise(p, PAGES * 4096, MADV_NOHUGEPAGE);
		for (int k = 0; k < PAGES; k++) p[k * 4096] = 1;
		munmap(p, PAGES * 4096);
	}
}

static void forks(long n) {
	for (long i = 0; i < n; i++) {
		pid_t p = fork();
		if (!p) _exit(0);
		waitpid(p, 0, 0);
	}
}

static void switches(long n) {
	int a[2], b[2];
	char c = 0;
	if (pipe(a) || pipe(b)) return;
	pid_t p = fork();
	if (!p) {
		close(a[1]);
		while (read(a[0], &c, 1) == 1 && write(b[1], &c, 1) == 1) {}
		_exit(0);
	}
	for (long i = 0; i < n; i++)
		if (write(a[1], &c, 1) != 1 || read(b[0], &c, 1) != 1) break;
	close(a[0]), close(a[1]), close(b[0]), close(b[1]);
	waitpid(p, 0, 0);
}

static void atomics(long n) {
	static _Atomic uint64_t x;
	for (long i = 0; i < n; i++) atomic_fetch_add(&x, 1);
	sink = x;
}

// Two plain stores by one thread, two plain loads by another: x86 never shows them in the wrong order, arm64 may.
static _Atomic int mp_data, mp_flag, mp_round;
static long mp_bad;
enum { MP = 200000 };

static void *mp_reader(void *arg) {
	(void)arg;
	for (int i = 1; i <= MP; i++) {
		while (atomic_load_explicit(&mp_flag, memory_order_relaxed) != i) {}
		__asm__ volatile("" : : : "memory");
		if (atomic_load_explicit(&mp_data, memory_order_relaxed) != i) mp_bad++;
		atomic_store(&mp_round, i);
	}
	return 0;
}

static const struct { const char *name; void (*run)(long); double units; } jobs[] = {
	{"integer round", hash, 1},   {"random load, 16 MB", load_random, 1}, {"byte loop with stores", bytes, 1},
	{"copy, per KB", copying, 64}, {"function call", calls, 21891},        {"indirect call", jumps, 1},
	{"double precision step", floats, 1}, {"vector step", vectors, 1},    {"atomic add", atomics, 1},
	{"system call", syscalls, 1}, {"page fault", faults, 1},              {"fork, exit, wait", forks, 1},
	{"two process switches", switches, 1},
};

int main(int argc, char **argv) {
	int first = getpid() == 1;
	if (first) {
		double up = 0;
		mkdir("/proc", 0755);
		mount("proc", "/proc", "proc", 0, 0);
		FILE *f = fopen("/proc/uptime", "r");
		if (f && fscanf(f, "%lf", &up) == 1) printf("BENCH process 1 after = %.2f s\n", up);
		if (f) fclose(f);
	}
	setvbuf(stdout, 0, _IOLBF, 0);
	const char *only = argc > 1 && !first ? argv[1] : 0;
	chase = malloc(CHASE * sizeof *chase), text = malloc(TEXT), copy = malloc(TEXT);
	uint32_t at = 0;
	for (uint32_t i = 0; i < CHASE; i++) {
		uint32_t next = (at * 1664525u + 1013904223u) & (CHASE - 1);
		chase[at] = next, at = next;
	}
	for (int i = 0; i < TEXT; i++) text[i] = i * 7 ^ i >> 3;
	for (unsigned j = 0; j < sizeof jobs / sizeof *jobs; j++) {
		if (only && !strstr(jobs[j].name, only)) continue;
		long n = j >= 10 ? 8 : 64;
		double took;
		for (;;) {
			double start = now();
			jobs[j].run(n);
			took = now() - start;
			if (took >= SLICE / 2) break;
			n = took < SLICE / 40 ? n * 10 : (long)(n * SLICE / took) + 1;
		}
		printf("BENCH %s = %.2f ns\n", jobs[j].name, took / (n * jobs[j].units));
	}
	if (sysconf(_SC_NPROCESSORS_ONLN) > 1 && !only) {
		pthread_t t;
		pthread_create(&t, 0, mp_reader, 0);
		for (int i = 1; i <= MP; i++) {
			atomic_store_explicit(&mp_data, i, memory_order_relaxed);
			__asm__ volatile("" : : : "memory");
			atomic_store_explicit(&mp_flag, i, memory_order_relaxed);
			while (atomic_load(&mp_round) != i) {}
		}
		pthread_join(t, 0);
		printf("BENCH messages seen out of order = %ld of %d\n", mp_bad, MP);
	}
	printf("BENCH end\n");
	if (first) sync(), reboot(RB_POWER_OFF), pause();
	return 0;
}

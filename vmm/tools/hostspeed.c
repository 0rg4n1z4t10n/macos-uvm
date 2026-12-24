/* How quick is this Mac right now? One line: what a cpuid takes (on GitHub's Macs, which are VMs, each one leaves the VM, and so does every exit of
 * ours more than once), what the first use of a page takes, and a loop of plain arithmetic. Takes some 0.1 s. */
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <time.h>

static double now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e6 + t.tv_nsec / 1e3;
}

int main(void)
{
	enum { EXITS = 500, SIZE = 32 << 20 };
	unsigned a, c;
	volatile uint64_t x = 1;
	double t = now(), exit_us, page_us;
	for (int i = 0; i < EXITS; i++)
		__asm__ volatile("cpuid" : "=a"(a) , "=c"(c) : "a"(0) : "rbx", "rdx");
	exit_us = (now() - t) / EXITS;
	volatile char *p = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (p == MAP_FAILED)
		return 1;
	t = now();
	for (int i = 0; i < SIZE; i += 4096)
		p[i] = 1;
	page_us = (now() - t) / (SIZE / 4096);
	t = now();
	for (int i = 0; i < 20000000; i++)
		x = x * 6364136223846793005ull + 1;
	printf("cpuid %.2f us, first use of a page %.2f us, arithmetic %.0f ms\n", exit_us, page_us, (now() - t) / 1e3);
	return 0;
}

/* Test tool: memnow [MB]. Can a program lock memory and use a lot of it right after the start? Says when, in seconds of uptime. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>

static double uptime(void)
{
	struct timespec t;
	clock_gettime(CLOCK_UPTIME_RAW, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static unsigned char *map(size_t size)
{
	void *p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	return p == MAP_FAILED ? NULL : p;
}

int main(int argc, char **argv)
{
	size_t size = (size_t)(argc > 1 ? atoi(argv[1]) : 0) << 20, bad = 0;
	double began = uptime();
	unsigned char *p = map(1 << 20);
	int error = p == NULL ? ENOMEM : mlock(p, 1 << 20) != 0 ? errno : 0;

	printf("mlock %.3f %s\n", began, error ? strerror(error) : "ok");
	if (size == 0)
		return error != 0;
	began = uptime();
	if ((p = map(size)) == NULL) {
		printf("use %.3f %s\n", began, strerror(errno));
		return 1;
	}
	for (size_t i = 0; i < size; i += 4096)
		*(size_t *)(p + i) = i ^ 0x5a5a5a5a;
	for (size_t i = 0; i < size; i += 4096)
		bad += *(size_t *)(p + i) != (i ^ 0x5a5a5a5a);
	printf("use %.3f %zu MB in %.3f s, %zu pages wrong\n", began, size >> 20, uptime() - began, bad);
	return bad != 0 || error != 0;
}

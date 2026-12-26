#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static double
now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

int
main(int argc, char **argv)
{
	size_t len = (size_t)1 << 30, pg = (size_t)getpagesize();
	volatile uint64_t acc = 0;
	double t;
	char *m;

	if (argc > 2 && strcmp(argv[1], "-t") == 0) {
		len = (size_t)atoi(argv[2]) << 20;
		m = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
		if (m == MAP_FAILED)
			return 1;
		t = now();
		for (size_t i = 0; i < len; i += pg)
			m[i] = 1;
		printf("%.0f\n", now() - t);
		return 0;
	}
	m = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	if (m == MAP_FAILED)
		return 1;
	t = now();
	for (size_t i = 0; i < len; i += pg)
		m[i] = 1;
	printf("hostbench: first touch 1 GiB %.0f ms", now() - t);
	t = now();
	memset(m, 2, len);
	printf(", memset 1 GiB %.0f ms", now() - t);
	munmap(m, len);

	t = now();
	for (uint64_t i = 0; i < 300000000; i++)
		acc = acc * 6364136223846793005ULL + i;
	printf(", 300M multiply-adds %.0f ms", now() - t);

	if (argc > 1) {
		int fd = open(argv[1], O_RDONLY);
		size_t chunk = (size_t)1 << 20, total = 0;
		char *buf = malloc(chunk);

		if (fd >= 0 && buf) {
			fcntl(fd, F_NOCACHE, 1);
			t = now();
			while (total < ((size_t)512 << 20) && read(fd, buf, chunk) > 0)
				total += chunk;
			printf(", read %zu MB uncached %.0f ms", total >> 20, now() - t);
			close(fd);
		}
		free(buf);
	}
	printf("\n");
	return (int)(acc & 0);
}

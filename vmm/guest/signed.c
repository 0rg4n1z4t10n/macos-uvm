/* Test tool: how far the kernel has hashes for a file, from its start: signed FILE...
 * signed -a CACHE...: hand over the signature of a library cache first, step by step as dyld does. */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static void add(const char *path)
{
	static char head[16384];
	uint64_t at, size;
	unsigned rest[3];
	int fd = open(path, O_RDONLY);
	if (fd < 0 || pread(fd, head, sizeof head, 0) != sizeof head) {
		printf("%s: %s\n", path, strerror(errno));
		return;
	}
	memcpy(&at, head + 0x28, 8);
	memcpy(&size, head + 0x30, 8);
	fsignatures_t part = {.fs_blob_start = (void *)at, .fs_blob_size = size};
	int bad = fcntl(fd, F_ADDFILESIGS_RETURN, &part);
	printf("  %llu bytes at %llu: %s, up to %lld\n", size, at, bad ? strerror(errno) : "taken", (long long)part.fs_file_start);
	char *page = mmap(NULL, sizeof head, PROT_READ | PROT_EXEC, MAP_PRIVATE, fd, 0);
	printf("  first page: %s\n", page == MAP_FAILED ? strerror(errno) : memcmp(page, head, sizeof head) ? "different" : "maps");
	if (size == 4096 && pread(fd, rest, sizeof rest, (off_t)at + 8192) == sizeof rest) {
		part = (fsignatures_t){.fs_blob_start = (void *)(at + 8192), .fs_blob_size = __builtin_bswap32(rest[1])};
		bad = fcntl(fd, F_ADDFILESIGS_RETURN, &part);
		printf("  second part, %zu bytes: %s, up to %lld\n", part.fs_blob_size, bad ? strerror(errno) : "taken", (long long)part.fs_file_start);
	}
	close(fd);
}

int main(int argc, char **argv)
{
	int all = argc > 1 && !strcmp(argv[1], "-a");
	for (int i = 1 + all; i < argc; i++) {
		if (all)
			add(argv[i]);
		fsignatures_t all = {0};
		int fd = open(argv[i], O_RDONLY);
		if (fd < 0 || fcntl(fd, F_ADDFILESIGS_RETURN, &all) < 0)
			printf("%s: none, %s\n", argv[i], strerror(errno));
		else
			printf("%s: up to %lld\n", argv[i], (long long)all.fs_file_start);
		if (fd >= 0)
			close(fd);
	}
	return 0;
}

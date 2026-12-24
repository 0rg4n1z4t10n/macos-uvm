/* Test tool: how far the kernel has hashes for a file, from its start: signed FILE...
 * signed -a CACHE...: hand over the signature of a library cache first, step by step as dyld does.
 * signed -p PID...: other processes' code signing flags; without PID, all that have enforcement of their own.
 * signed -l LIBRARY...: this process's code signing flags, then each library loaded. */
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

int csops(pid_t pid, unsigned ops, void *data, size_t size);

static void flags(const char *when, pid_t pid)
{
	uint32_t f = 0;
	csops(pid, 0, &f, sizeof f);
	printf("  %s: %#x%s%s%s%s\n", when, f, f & 1 ? " valid" : "", f & 0x100 ? " hard" : "", f & 0x200 ? " kill" : "", f & 0x1000 ? " enforcement" : "");
	fflush(stdout);
}

static void add(const char *path)
{
	static char head[16384];
	uint64_t at, size;
	uint64_t rest[2];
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
	if (size == 4096 && pread(fd, rest, sizeof rest, (off_t)(at + size - sizeof rest)) == sizeof rest) {
		part = (fsignatures_t){.fs_blob_start = (void *)rest[0], .fs_blob_size = rest[1]};
		bad = fcntl(fd, F_ADDFILESIGS_RETURN, &part);
		printf("  second part, %zu bytes: %s, up to %lld\n", part.fs_blob_size, bad ? strerror(errno) : "taken", (long long)part.fs_file_start);
	}
	close(fd);
}

int main(int argc, char **argv)
{
	if (argc > 1 && !strcmp(argv[1], "-l")) {
		int loaded = 0;
		flags("before", 0);
		for (int i = 2; i < argc; i++)
			loaded += dlopen(argv[i], RTLD_NOW) != NULL;
		printf("  %d of %d loaded\n", loaded, argc - 2);
		flags("after", 0);
		return 0;
	}
	if (argc > 1 && !strcmp(argv[1], "-p")) {
		uint32_t f;
		char name[64];
		for (int i = 2; i < argc; i++)
			flags(argv[i], atoi(argv[i]));
		for (pid_t pid = 1; argc == 2 && pid < 100000; pid++)
			if (!csops(pid, 0, &f, sizeof f) && f & 0x1000)
				printf("  %d %s %#x\n", pid, proc_name(pid, name, sizeof name) > 0 ? name : "?", f);
		return 0;
	}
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

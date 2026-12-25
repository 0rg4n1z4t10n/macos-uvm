#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

/* poke drop PATH... | sync PATH | write PATH KB... | mounts */
int
main(int argc, char **argv)
{
	const char *op = argc > 1 ? argv[1] : "";

	for (int i = 2; i < argc && strcmp(op, "drop") == 0; i++) {
		int e = rename(argv[i], "/dev/null/x");
		printf("drop: %d %s\n", e, strerror(errno));
	}
	if (strcmp(op, "sync") == 0) {
		struct stat st;
		int fd = open(argv[2], O_RDONLY);
		void *p;

		if (fd < 0 || fstat(fd, &st) != 0)
			return (perror("sync: open"), 1);
		p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0);
		if (p == MAP_FAILED || msync(p, (size_t)st.st_size, MS_INVALIDATE | (argc > 3 ? MS_ASYNC : MS_SYNC)) != 0)
			return (perror("sync: msync"), 1);
		printf("sync: %lld bytes\n", (long long)st.st_size);
	}
	if (strcmp(op, "write") == 0)
		for (int how = 0; how < 3; how++) {
			printf("%s:", how == 0 ? "anonymous" : how == 1 ? "one byte off" : "wired");
			for (int i = 3; i < argc; i++) {
				size_t len = (size_t)atoi(argv[i]) << 10;
				char *p = mmap(NULL, len + 8192, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
				int fd = open(argv[2], O_WRONLY | O_CREAT | O_TRUNC, 0644);
				ssize_t n;

				memset(p, 'x', len + 8192);
				if (how == 2)
					mlock(p, len);
				n = write(fd, p + (how == 1), len);
				if (n == (ssize_t)len)
					printf(" %s", argv[i]);
				else
					printf(" (%s: %zd %s)", argv[i], n, n < 0 ? strerror(errno) : "");
				close(fd);
				munmap(p, len + 8192);
			}
			printf("\n");
		}
	if (strcmp(op, "mounts") == 0) {
		struct statfs *m;
		int n = getmntinfo(&m, MNT_NOWAIT);
		struct stat st;

		for (int i = 0; i < n; i++)
			if (strstr(m[i].f_fstypename, "irtio") != NULL || strstr(m[i].f_fstypename, "irtIO") != NULL)
				printf("%s from %s on %s, block %u, best %d, inode %llu\n", m[i].f_fstypename, m[i].f_mntfromname, m[i].f_mntonname,
				    m[i].f_bsize, m[i].f_iosize, stat(m[i].f_mntonname, &st) == 0 ? (unsigned long long)st.st_ino : 0);
	}
	return (0);
}

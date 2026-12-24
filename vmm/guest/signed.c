/* Test tool: how far the kernel has hashes for a file, from its start: signed FILE... */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	for (int i = 1; i < argc; i++) {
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

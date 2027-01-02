/* uvm-init sha256 FILE...: each file's SHA-256 (FIPS 180-4) as shasum -a 256 prints it, for build steps in a guest
 * whose system has no tool for it, such as macOS's recovery (no openssl; its shasum lacks Perl's modules). */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include "sha256.h"

static int digest(int fd, char out[65])
{
	static uint8_t buf[1 << 16];
	uint8_t hash[32];
	sha256_state s;
	sha256_begin(&s);
	for (;;) {
		ssize_t n = read(fd, buf, sizeof buf);
		if (n < 0 && errno == EINTR)
			continue;
		if (n < 0)
			return -1;
		if (n == 0)
			break;
		sha256_add(&s, buf, (size_t)n);
	}
	sha256_end(&s, hash);
	for (int i = 0; i < 32; i++)
		snprintf(out + 2 * i, 3, "%02x", hash[i]);
	return 0;
}

int sha256_main(int argc, char **argv)
{
	char hex[65];
	int status = 0;
	if (argc < 2) {
		fputs("usage: uvm-init sha256 FILE...\n", stderr);
		return 64;
	}
	for (int i = 1; i < argc; i++) {
		int fd = strcmp(argv[i], "-") ? open(argv[i], O_RDONLY) : 0;
		if (fd < 0 || digest(fd, hex) != 0) {
			fprintf(stderr, "sha256: %s: %s\n", argv[i], strerror(errno));
			status = 1;
		} else
			printf("%s  %s\n", hex, argv[i]);
		if (fd > 0)
			close(fd);
	}
	return status;
}

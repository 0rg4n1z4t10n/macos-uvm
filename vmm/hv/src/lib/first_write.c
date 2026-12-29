/* SPDX-License-Identifier: Apache-2.0
 *
 * The first write to a new clone of a large file takes APFS 0.12 s, wherever it goes, and a guest waits for it at its own first write [M5 Max, 29 December 2026].
 * So the last bytes of a disk are written back as they are when it is attached: a partition table's second copy, which a running guest leaves alone.
 */
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/first_write.h>

struct disk {
	int fd;
	off_t end;
};

static void *
write_back(void *arg)
{
	struct disk *d = arg;
	char last[32];

	if (pread(d->fd, last, sizeof(last), d->end - (off_t)sizeof(last)) == (ssize_t)sizeof(last))
		(void)!pwrite(d->fd, last, sizeof(last), d->end - (off_t)sizeof(last));
	close(d->fd);
	free(d);
	return NULL;
}

void
uvm_first_write(int fd)
{
	struct disk *d;
	struct stat st;
	pthread_t thread;

	if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 1 << 20 || (d = malloc(sizeof(*d))) == NULL)
		return;
	d->end = st.st_size;
	if ((d->fd = dup(fd)) < 0 || pthread_create(&thread, NULL, write_back, d) != 0) {
		close(d->fd);
		free(d);
		return;
	}
	pthread_detach(thread);
}

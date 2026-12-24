/*
 * UVM_VMM_READY=FILE: the kernel as kcboot.c leaves it in guest memory after copying, trimming and changing it, kept from one start for the next.
 * That start maps the file in place of the memory, privately: no copy, and a page comes from the file when the guest first uses it.
 * The file's first page holds a key, everything that the content depends on. With another key the file is made again.
 * It's written under a name of its own and renamed when it's complete and on the disk, so a start at the same time finds the old file, the new one or none.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/firmware/ready.h>
#include <xhyve/vmm/vmm_mem.h>

#define PAGE 4096
#define BLOCK 65536

struct head {
	char magic[16];
	struct ready what;
	char key[PAGE - 16 - sizeof(struct ready)];
};
_Static_assert(sizeof(struct head) == PAGE, "one page");
static const char magic[16] = "uvm-ready-1";

bool
ready_map(const char *path, const char *key, uint8_t *guest, uint64_t limit, struct ready *out)
{
	struct head h;
	struct stat st;
	bool ok;
	int fd = open(path, O_RDONLY | O_CLOEXEC);

	if (fd < 0)
		return false;
	ok = read(fd, &h, sizeof(h)) == (ssize_t)sizeof(h) && memcmp(h.magic, magic, sizeof(magic)) == 0 &&
	    strncmp(h.key, key, sizeof(h.key)) == 0 && fstat(fd, &st) == 0 && h.what.size != 0 && h.what.size % PAGE == 0 && h.what.gpa % PAGE == 0 &&
	    h.what.size <= limit && h.what.gpa <= limit - h.what.size && (uint64_t)st.st_size == PAGE + h.what.size;
	ok = ok && vmm_mem_file(h.what.gpa, guest + h.what.gpa, (size_t)h.what.size, fd, PAGE) == 0;
	close(fd);
	if (ok)
		*out = h.what;
	return ok;
}

void
ready_save(const char *path, const char *key, const uint8_t *guest, const struct ready *what)
{
	static const uint8_t zero[BLOCK];
	struct head h;
	char name[1024];
	int fd;

	memset(&h, 0, sizeof(h));
	memcpy(h.magic, magic, sizeof(magic));
	h.what = *what;
	if (strlen(key) >= sizeof(h.key) || snprintf(name, sizeof(name), "%s.%d", path, (int)getpid()) >= (int)sizeof(name))
		return;
	memcpy(h.key, key, strlen(key));
	if ((fd = open(name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600)) < 0) {
		fprintf(stderr, "kcboot: %s: %s\n", name, strerror(errno));
		return;
	}
	bool ok = ftruncate(fd, (off_t)(PAGE + what->size)) == 0;
	for (uint64_t at = 0; ok && at < what->size; at += BLOCK) {
		size_t n = what->size - at < BLOCK ? (size_t)(what->size - at) : BLOCK;
		if (memcmp(guest + what->gpa + at, zero, n) != 0)
			ok = pwrite(fd, guest + what->gpa + at, n, (off_t)(PAGE + at)) == (ssize_t)n;
	}
	ok = ok && pwrite(fd, &h, sizeof(h), 0) == (ssize_t)sizeof(h) && fsync(fd) == 0;
	ok = close(fd) == 0 && ok;
	if (!ok || rename(name, path) != 0) {
		fprintf(stderr, "kcboot: the prepared kernel isn't kept: %s\n", strerror(errno));
		unlink(name);
	} else
		fprintf(stderr, "kcboot: the prepared kernel is kept, %llu KB\n", (unsigned long long)what->size / 1024);
}

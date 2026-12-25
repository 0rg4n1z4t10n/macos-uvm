/*
 * UVM_VMM_READY=FILE: the kernel as kcboot.c leaves it in guest memory after copying, trimming and changing it, kept from one start for the next.
 * That start maps the file in place of the memory, privately: no copy, and a page comes from the file when the guest first uses it.
 * The file's first page holds a key, everything that the content depends on. With another key the file is made again.
 * UVM_VMM_READY_HOW=own: the parts that the kernel writes to are copied beforehand, since a page that the guest reads first and writes to later leaves the
 * VM twice. UVM_VMM_READY_HOW=read: the file is read into the memory by several threads instead.
 * It's written under a name of its own and renamed when it's complete and on the disk, so a start at the same time finds the old file, the new one or none.
 */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xhyve/firmware/ready.h>
#include <xhyve/vmm/vmm_mem.h>

#define PAGE 4096
#define BLOCK 65536
#define READERS 4
#define KERNEL_BASE 0xffffff8000000000ull

struct head {
	char magic[16];
	struct ready what;
	char key[PAGE - 16 - sizeof(struct ready)];
};
_Static_assert(sizeof(struct head) == PAGE, "one page");
static const char magic[16] = "uvm-ready-1";

struct part {
	int fd;
	uint8_t *to;
	uint64_t at, size;
	bool ok;
};

static void *
read_part(void *arg)
{
	struct part *p = arg;

	for (p->ok = true; p->ok && p->size != 0;) {
		ssize_t n = pread(p->fd, p->to, (size_t)p->size, (off_t)p->at);
		if (n <= 0) {
			p->ok = false;
			break;
		}
		p->to += n, p->at += (uint64_t)n, p->size -= (uint64_t)n;
	}
	return NULL;
}

static bool
read_all(int fd, uint8_t *to, uint64_t size)
{
	struct part p[READERS];
	pthread_t t[READERS];
	uint64_t share = (size / READERS + PAGE - 1) & ~(uint64_t)(PAGE - 1);
	bool ok = true;

	for (int i = 0; i < READERS; i++) {
		uint64_t at = share * (uint64_t)i < size ? share * (uint64_t)i : size;
		p[i] = (struct part){fd, to + at, PAGE + at, size - at < share ? size - at : share, false};
		if (pthread_create(&t[i], NULL, read_part, &p[i]) != 0)
			exit(1);
	}
	for (int i = 0; i < READERS; i++) {
		pthread_join(t[i], NULL);
		ok = ok && p[i].ok;
	}
	return ok;
}

/* The segments of the collection at WHAT->header that are writable, and the header of each kext, which the kernel changes too. Returns the pages. */
uint64_t
ready_own(uint8_t *guest, const struct ready *what)
{
	uint64_t start = KERNEL_BASE + what->gpa, end = start + what->size, pages = 0;

	if (what->header < start || what->header > end - PAGE)
		return 0;
	const uint8_t *mh = guest + (what->header - KERNEL_BASE), *lc = mh + 32, *last = guest + what->gpa + what->size;
	uint32_t count;
	memcpy(&count, mh + 16, 4);
	for (uint32_t i = 0; i < count && last - lc >= 72; i++) {
		uint32_t cmd, size, prot;
		uint64_t from, length;
		memcpy(&cmd, lc, 4), memcpy(&size, lc + 4, 4);
		if (size < 8)
			break;
		memcpy(&from, lc + (cmd == 0x19 ? 24 : 8), 8), memcpy(&length, lc + 32, 8), memcpy(&prot, lc + 60, 4);
		if (cmd == 0x80000035)
			length = PAGE;
		else if (cmd != 0x19 || !(prot & 2))
			length = 0;
		if (from >= start && from < end)
			for (uint64_t at = from & ~(uint64_t)(PAGE - 1); at < from + length && at < end; at += PAGE, pages++) {
				volatile uint8_t *p = guest + (at - KERNEL_BASE);
				*p = *p;
			}
		lc += size;
	}
	return pages;
}

bool
ready_map(const char *path, const char *key, uint8_t *guest, uint64_t limit, struct ready *out)
{
	struct head h;
	struct stat st;
	const char *how = getenv("UVM_VMM_READY_HOW");
	bool ok;
	int fd = open(path, O_RDONLY | O_CLOEXEC);

	if (fd < 0)
		return false;
	ok = read(fd, &h, sizeof(h)) == (ssize_t)sizeof(h) && memcmp(h.magic, magic, sizeof(magic)) == 0 &&
	    strncmp(h.key, key, sizeof(h.key)) == 0 && fstat(fd, &st) == 0 && h.what.size != 0 && h.what.size % PAGE == 0 && h.what.gpa % PAGE == 0 &&
	    h.what.size <= limit && h.what.gpa <= limit - h.what.size && (uint64_t)st.st_size == PAGE + h.what.size;
	if (ok && how != NULL && strcmp(how, "read") == 0) {
		if (!read_all(fd, guest + h.what.gpa, h.what.size)) {
			fprintf(stderr, "kcboot: %s: %s\n", path, strerror(errno));
			exit(1);
		}
	} else
		ok = ok && vmm_mem_file(h.what.gpa, guest + h.what.gpa, (size_t)h.what.size, fd, PAGE) == 0;
	close(fd);
	if (ok)
		*out = h.what;
	if (ok && how != NULL && strcmp(how, "own") == 0)
		fprintf(stderr, "kcboot: %llu pages of the kernel copied beforehand\n", (unsigned long long)ready_own(guest, out));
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

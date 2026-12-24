/*
 * UVM_VMM_READY=FILE: the kernel as kcboot.c leaves it in guest memory after copying, trimming and changing it, kept from one start for the next.
 * That start maps the file in place of the memory, privately: no copy, and a page comes from the file when the guest first uses it.
 * The file's first page holds a key, everything that the content depends on. With another key the file is made again.
 * It's written under a name of its own and renamed when it's complete and on the disk, so a start at the same time finds the old file, the new one or none.
 * UVM_VMM_READY=1 keeps the files beside the kernel collection (after links), UVM_VMM_READY=DIR/ in DIR: one file for each key, named by
 * its hash, so that VMs whose folders are new each time and different settings each find their own. A start that uses a file marks it
 * as used; making a new one deletes all but the READY_KEEP files used last, and helpers' leftovers.
 */
#include <dirent.h>
#include <limits.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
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
ready_path(const char *setting, const char *kc, const char *key, char *out, size_t size)
{
	char dir[PATH_MAX], real[PATH_MAX];
	uint64_t hash = 0xcbf29ce484222325ull;
	size_t n = strlen(setting);

	if (strcmp(setting, "1") == 0) {
		if (realpath(kc, real) == NULL)
			return false;
		*strrchr(real, '/') = '\0';
		snprintf(dir, sizeof(dir), "%s", real);
	} else if (n > 0 && setting[n - 1] == '/')
		snprintf(dir, sizeof(dir), "%.*s", (int)(n - 1), setting);
	else
		return snprintf(out, size, "%s", setting) < (int)size;
	for (const char *c = key; *c != '\0'; c++)
		hash = (hash ^ (uint8_t)*c) * 0x100000001b3ull;
	return snprintf(out, size, "%s/ready-%016llx.mem", dir, (unsigned long long)hash) < (int)size;
}

static void
tidy(const char *path)
{
	struct {
		char name[NAME_MAX + 1];
		time_t used;
	} kept[64];
	char dir[PATH_MAX], name[PATH_MAX];
	const char *slash = strrchr(path, '/');
	int count = 0;
	time_t now = time(NULL);
	DIR *d;

	if (slash == NULL || strncmp(slash + 1, "ready-", 6) != 0)
		return;
	snprintf(dir, sizeof(dir), "%.*s", (int)(slash - path), path);
	if ((d = opendir(dir)) == NULL)
		return;
	for (struct dirent *e; (e = readdir(d)) != NULL;) {
		struct stat st;
		const char *end = strstr(e->d_name, ".mem");
		if (strncmp(e->d_name, "ready-", 6) != 0 || end == NULL)
			continue;
		snprintf(name, sizeof(name), "%s/%s", dir, e->d_name);
		if (stat(name, &st) != 0)
			continue;
		if (end[4] != '\0') {
			if (now - st.st_mtime > 600)
				unlink(name);
		} else if (count < 64) {
			snprintf(kept[count].name, sizeof(kept[count].name), "%s", e->d_name);
			kept[count++].used = st.st_mtime;
		}
	}
	closedir(d);
	while (count > READY_KEEP) {
		int oldest = 0;
		for (int i = 1; i < count; i++)
			if (kept[i].used < kept[oldest].used)
				oldest = i;
		snprintf(name, sizeof(name), "%s/%s", dir, kept[oldest].name);
		if (strcmp(name, path) != 0)
			unlink(name);
		kept[oldest] = kept[--count];
	}
}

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
	if (ok)
		(void)futimes(fd, NULL);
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
	if ((fd = open(name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644)) < 0) {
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
	} else {
		fprintf(stderr, "kcboot: the prepared kernel is kept, %llu KB\n", (unsigned long long)what->size / 1024);
		tidy(path);
	}
}

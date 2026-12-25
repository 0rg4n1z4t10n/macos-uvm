/* macOS keeps what it knows of a shared folder (virtio-fs) without ever asking the host again: a name leads to the same file
 * even after the host has replaced or removed it, and contents that were read once stay. */
#include "agent_int.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

/* The kernel looks up what is to be renamed without its cache and drops the name from there, and only then finds that there is
 * no such place to move it to. */
static void forget_name(const char *path)
{
	(void)rename(path, "/dev/null/nowhere");
}

/* False if the name doesn't lead to a file any more, or to none that can be read. */
static int forget_contents(const char *path)
{
	struct stat st;
	int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
	int file = 0;
	void *p;

	if (fd < 0)
		return 0;
	if (fstat(fd, &st) == 0 && (file = S_ISREG(st.st_mode)) && st.st_size > 0 &&
	    (p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0)) != MAP_FAILED) {
		msync(p, (size_t)st.st_size, MS_SYNC | MS_INVALIDATE);
		munmap(p, (size_t)st.st_size);
	}
	close(fd);
	return file;
}

static long refresh_at(const char *mount, const struct json *paths)
{
	char path[PATH_MAX];
	long n = 0;

	for (const struct json *p = paths->child; p; p = p->next) {
		const char *name = json_string(p);
		if (!name || (size_t)snprintf(path, sizeof(path), "%s/%s", mount, name) >= sizeof(path))
			continue;
		/* A new name for the same file would be another one to macOS, and what holds it open would keep the old contents. */
		if (!forget_contents(path))
			forget_name(path);
		n++;
	}
	return n;
}

#ifdef __APPLE__
/* Calls each() with every place where a shared folder is mounted. */
static void shares_each(void (*each)(const char *mount, void *arg), void *arg)
{
	int count = getfsstat(NULL, 0, MNT_NOWAIT);
	struct statfs *m = count > 0 ? calloc((size_t)count, sizeof(*m)) : NULL;

	count = m ? getfsstat(m, count * (int)sizeof(*m), MNT_NOWAIT) : 0;
	for (int i = 0; i < count; i++)
		if (!strcmp(m[i].f_fstypename, "AppleVirtIOFS"))
			each(m[i].f_mntonname, arg);
	free(m);
}

struct refresh {
	unsigned long long top;
	const struct json *paths;
	long n;
};

static void refresh_if_top(const char *mount, void *arg)
{
	struct refresh *r = arg;
	struct stat st;

	if (!stat(mount, &st) && st.st_ino == r->top)
		r->n += refresh_at(mount, r->paths);
}

static void settle(const char *mount, void *arg)
{
	struct statfs s;

	(void)arg;
	/* uvm-vmm answers this one once it has passed on what the host's file events hold. */
	statfs(mount, &s);
}
#endif

void shares_settle(void)
{
#ifdef __APPLE__
	shares_each(settle, NULL);
#endif
}

void refresh_serve(struct conn *c, struct json *req)
{
	const char *at = json_string(json_get(req, "at")), *top = json_string(json_get(req, "top"));
	const struct json *paths = json_get(req, "paths");
	char answer[64];
	long n = 0;

	if (!paths || paths->type != JSON_ARRAY || (!at && !top)) {
		conn_sendf(c, F_ERROR, "refresh needs paths, and top or at");
		return;
	}
	if (at)
		n = refresh_at(at, paths);
#ifdef __APPLE__
	else {
		struct refresh r = { .top = strtoull(top, NULL, 10), .paths = paths };

		shares_each(refresh_if_top, &r);
		n = r.n;
	}
#endif
	int len = snprintf(answer, sizeof(answer), "{\"refreshed\":%ld}", n);
	conn_send(c, F_RESPONSE, answer, (size_t)len);
}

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

/* macOS remembers that a name led nowhere, so each is asked for once only. */
#define FORGET ".uvm-forget:%llx:"
#define SETTLE ".uvm-settle:%llx"
#define NUMBER 16

/* Once uvm-vmm has been asked for the first name, it says of the file that it is gone, but macOS checks that only on the way to
 * rename (or remove) something. Then it looks the name up again, and only after that it finds that there is no such place to
 * move the file to. False if the name is too long. */
static int forget_name(const char *path)
{
	const char *name = strrchr(path, '/') + 1;
	char ask[PATH_MAX];

	if (strlen(FORGET) + NUMBER + strlen(name) > NAME_MAX || (size_t)snprintf(ask, sizeof(ask), "%.*s" FORGET "%s",
	    (int)(name - path), path, (unsigned long long)now_ns(), name) >= sizeof(ask))
		return 0;
	(void)access(ask, F_OK);
	(void)rename(path, "/dev/null/nowhere");
	return 1;
}

/* For a file that a program has open. It stays open on the host's side as long as macOS remembers it. */
static void forget_contents(const char *path)
{
	struct stat st;
	int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
	void *p;

	if (fd < 0)
		return;
	if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0 &&
	    (p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0)) != MAP_FAILED) {
		msync(p, (size_t)st.st_size, MS_SYNC | MS_INVALIDATE);
		munmap(p, (size_t)st.st_size);
	}
	close(fd);
}

static long refresh_at(const char *mount, const struct json *paths, int contents)
{
	char path[PATH_MAX];
	long n = 0;

	for (const struct json *p = paths ? paths->child : NULL; p; p = p->next) {
		const char *name = json_string(p);
		if (!name || (size_t)snprintf(path, sizeof(path), "%s/%s", mount, name) >= sizeof(path))
			continue;
		if (contents || !forget_name(path))
			forget_contents(path);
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
	const struct json *names, *contents;
	long n;
};

static void refresh_if_top(const char *mount, void *arg)
{
	struct refresh *r = arg;
	struct stat st;

	if (!stat(mount, &st) && st.st_ino == r->top)
		r->n += refresh_at(mount, r->names, 0) + refresh_at(mount, r->contents, 1);
}

static void settle(const char *mount, void *arg)
{
	char path[PATH_MAX];
	struct statfs s;

	(void)arg;
	/* After the first, uvm-vmm answers the second once it has passed on what the host's file events hold. */
	if ((size_t)snprintf(path, sizeof(path), "%s/" SETTLE, mount, (unsigned long long)now_ns()) < sizeof(path) && access(path, F_OK) && errno == ENOENT)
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
	const struct json *names = json_get(req, "names"), *contents = json_get(req, "contents");
	char answer[64];
	long n = 0;

	if ((names && names->type != JSON_ARRAY) || (contents && contents->type != JSON_ARRAY) || (!at && !top)) {
		conn_sendf(c, F_ERROR, "refresh needs top or at, and lists of paths");
		return;
	}
	if (at)
		n = refresh_at(at, names, 0) + refresh_at(at, contents, 1);
#ifdef __APPLE__
	else {
		struct refresh r = { .top = strtoull(top, NULL, 10), .names = names, .contents = contents };

		shares_each(refresh_if_top, &r);
		n = r.n;
	}
#endif
	int len = snprintf(answer, sizeof(answer), "{\"refreshed\":%ld}", n);
	conn_send(c, F_RESPONSE, answer, (size_t)len);
}

/* The shared folder: fuse_server.c by itself, then as a virtio-fs device. */
#include "testvm.h"
#include "fuse.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <poll.h>
#include <pthread.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/xattr.h>
#include <unistd.h>
#include <xhyve/share_watch.h>

#ifdef __APPLE__
#define st_mtim st_mtimespec
#define setxattr(path, name, value, size, flags) setxattr(path, name, value, size, 0, flags)
#endif
TEST_DEVICE(test_pci_de_vfs);

#define SCALE (getenv("TEST_SCALE") ? atoi(getenv("TEST_SCALE")) : 1)
#define NAMED(s) s, sizeof(s)

static char base[64], top[80], outside[80];

static int
drop(const char *path, const struct stat *st, int flag, struct FTW *f)
{
	(void)st, (void)flag, (void)f;
	return (remove(path));
}

static void
folder_new(void)
{
	char path[128];
	FILE *f;

	snprintf(base, sizeof(base), "%s/uvm-fs-XXXXXX", access("/dev/shm", W_OK) == 0 ? "/dev/shm" : "/tmp");
	CHECK(mkdtemp(base) != NULL);
	snprintf(top, sizeof(top), "%s/top", base);
	snprintf(outside, sizeof(outside), "%s/outside", base);
	CHECK(mkdir(top, 0755) == 0 && mkdir(outside, 0755) == 0);
	snprintf(path, sizeof(path), "%s/secret", outside);
	CHECK((f = fopen(path, "w")) != NULL && fputs("secret", f) >= 0 && fclose(f) == 0);
}

static void folder_drop(void) { nftw(base, drop, 16, FTW_DEPTH | FTW_PHYS); }

static const char *
host(const char *name)
{
	static __thread char path[4][512];
	static __thread int n;

	n = (n + 1) & 3;
	snprintf(path[n], sizeof(path[n]), "%s/%s", top, name);
	return (path[n]);
}

static void
host_file(const char *name, const char *text)
{
	FILE *f = fopen(host(name), "w");

	CHECK(f != NULL && fputs(text, f) >= 0 && fclose(f) == 0);
}

/* A guest that calls the server directly; one for each thread */
struct guest {
	struct fuse_server *fs;
	struct fuse_scratch scratch;
	uint8_t in[1 << 17], out[1 << 17];
	size_t reply;		/* without the header */
};

#define REPLY(g, type) ((type *)(void *)(g)->out)

/* The error the guest gets, as a positive number. The reply is cut into pieces, as guests do. */
static int
call(struct guest *g, uint32_t op, uint64_t node, const void *arg, size_t arg_len, const void *more, size_t more_len)
{
	struct fout head = { .error = -9999 };
	struct fin h = { .len = (uint32_t)(sizeof(h) + arg_len + more_len), .opcode = op, .unique = 77, .nodeid = node };
	struct iovec in[] = { { &h, sizeof(h) }, { (void *)(uintptr_t)(arg != NULL ? arg : ""), arg_len },
		{ (void *)(uintptr_t)(more != NULL ? more : ""), more_len } };
	struct iovec out[] = { { &head, sizeof(head) }, { g->out, 24 }, { g->out + 24, sizeof(g->out) - 24 } };
	size_t n = fuse_server_request(g->fs, &g->scratch, in, 3, out, 3);

	if (n == 0)
		return (-1);
	CHECK(n == head.len && n >= sizeof(head) && head.unique == 77 && head.error <= 0);
	CHECK(head.error == 0 || n == sizeof(head));
	g->reply = n - sizeof(head);
	return (-head.error);
}

static struct guest *
guest_on(struct fuse_server *fs)
{
	struct guest *g = calloc(1, sizeof(*g));

	g->fs = fs;
	return (g);
}

static struct guest *
guest_new(const struct fuse_options *o)
{
	struct finit in = { 7, 38, 1 << 17, ~0u };
	struct guest *g = guest_on(fuse_server_open(top, o));

	CHECK(g->fs != NULL);
	CHECK(call(g, INIT, 0, &in, sizeof(in), NULL, 0) == 0);
	CHECK(g->reply == 64 && REPLY(g, struct finit_out)->major == 7 && REPLY(g, struct finit_out)->minor == 31);
	return (g);
}

static uint64_t
look(struct guest *g, uint64_t dir, const char *name)
{
	int e = call(g, LOOKUP, dir, name, strlen(name) + 1, NULL, 0);

	if (e != 0) {
		errno = e;
		return (0);
	}
	CHECK(g->reply == sizeof(struct fentry));
	return (REPLY(g, struct fentry)->nodeid);
}

static struct fcreated
create(struct guest *g, uint64_t dir, const char *name, uint32_t mode)
{
	uint32_t in[4] = { O_RDWR, mode, 0, 0 };

	CHECK(call(g, CREATE, dir, in, sizeof(in), name, strlen(name) + 1) == 0);
	CHECK(g->reply == sizeof(struct fcreated));
	return (*REPLY(g, struct fcreated));
}

static int
io(struct guest *g, uint32_t op, uint64_t fh, uint64_t offset, uint32_t size, const void *data)
{
	struct fio in = { .fh = fh, .offset = offset, .size = size };

	return (call(g, op, 1, &in, sizeof(in), data, data != NULL ? size : 0));
}

static int
open_it(struct guest *g, uint32_t op, uint64_t node, uint32_t flags, uint64_t *fh)
{
	uint32_t in[2] = { flags, 0 };
	int e = call(g, op, node, in, sizeof(in), NULL, 0);

	if (e == 0)
		*fh = REPLY(g, struct fopen_out)->fh;
	return (e);
}

static void
release(struct guest *g, uint32_t op, uint64_t fh)
{
	uint64_t in[3] = { fh, 0, 0 };

	CHECK(call(g, op, 1, in, sizeof(in), NULL, 0) == 0);
}

static int
attr(struct guest *g, uint64_t node, struct fattr *a)
{
	uint64_t in[2] = { 0, 0 };
	int e = call(g, GETATTR, node, in, sizeof(in), NULL, 0);

	if (e == 0)
		*a = REPLY(g, struct fattr_out)->attr;
	return (e);
}

static int set(struct guest *g, uint64_t node, struct fsetattr in) { return (call(g, SETATTR, node, &in, sizeof(in), NULL, 0)); }

static int
rename_it(struct guest *g, uint64_t from, const char *name, uint64_t to, const char *newname, uint32_t flags)
{
	struct { uint64_t dir; uint32_t flags, padding; } in = { to, flags, 0 };
	char names[600];
	int n = snprintf(names, sizeof(names), "%s%c%s", name, 0, newname) + 1;

	return (call(g, flags == 0 ? RENAME : RENAME2, from, &in, flags == 0 ? 8 : 16, names, (size_t)n));
}

static void
guest_drop(struct guest *g)
{
	unsigned handles, nodes;

	call(g, DESTROY, 0, NULL, 0, NULL, 0);
	fuse_server_count(g->fs, &handles, &nodes);
	CHECK(handles == 0 && nodes == 0);
	free(g);
}

static const struct fuse_options plain = { .cache_ms = 1500 };

static void
test_files(void)
{
	struct guest *g = guest_new(&plain);
	static char data[100000], back[100000];
	struct fcreated c;
	struct fattr a;
	struct stat st;
	uint64_t fh, d;
	uint32_t dir[2] = { 0777, 0 };
	int fd;

	c = create(g, 1, "f", 0664);
	CHECK(c.entry.entry_valid == 1 && c.entry.entry_nsec == 500000000);
	CHECK(c.entry.attr.uid == 0 && c.entry.attr.gid == 0 && c.entry.attr.mode == (S_IFREG | 0664));
	CHECK(stat(host("f"), &st) == 0 && (st.st_mode & 07777) == 0664 && st.st_ino == c.entry.attr.ino);
	pattern(1, 0, data, sizeof(data));
	CHECK(io(g, WRITE, c.open.fh, 5000, sizeof(data), data) == 0 && *REPLY(g, uint32_t) == sizeof(data));
	CHECK((fd = open(host("f"), O_RDONLY)) >= 0 && pread(fd, back, sizeof(back), 5000) == sizeof(back));
	close(fd);
	CHECK(memcmp(data, back, sizeof(data)) == 0);
	CHECK(io(g, READ, c.open.fh, 5000, sizeof(data), NULL) == 0 && g->reply == sizeof(data) && memcmp(g->out, data, sizeof(data)) == 0);
	CHECK(io(g, READ, c.open.fh, 104000, 4096, NULL) == 0 && g->reply == 1000);
	CHECK(io(g, READ, c.open.fh, 1 << 20, 4096, NULL) == 0 && g->reply == 0);
	CHECK(io(g, READ, c.open.fh, INT64_MAX, 4096, NULL) == EINVAL);
	CHECK(io(g, READ, c.open.fh + 1, 0, 4096, NULL) == EBADF);
	release(g, RELEASE, c.open.fh);
	CHECK(io(g, READ, c.open.fh, 0, 4096, NULL) == EBADF);

	CHECK(set(g, c.entry.nodeid, (struct fsetattr){ .valid = 1 | 2 | 8 | 32, .mode = 06755, .uid = 5, .size = 10, .mtime = 12345, .mtimensec = 6 }) == 0);
	CHECK(stat(host("f"), &st) == 0 && (st.st_mode & 07777) == 0755 && st.st_size == 10 && st.st_mtim.tv_sec == 12345 && st.st_mtim.tv_nsec == 6);
	CHECK(st.st_uid == geteuid());
	chmod(host("f"), 06755);
	CHECK(attr(g, c.entry.nodeid, &a) == 0 && a.mode == (S_IFREG | 0755) && a.size == 10 && a.uid == 0);

	CHECK(call(g, MKDIR, 1, dir, sizeof(dir), NAMED("d")) == 0);
	d = REPLY(g, struct fentry)->nodeid;
	CHECK(stat(host("d"), &st) == 0 && st.st_mode == (S_IFDIR | 0777));
	CHECK(call(g, MKDIR, 1, dir, sizeof(dir), NAMED("d")) == EEXIST);
	CHECK(call(g, SYMLINK, d, "link\0/etc/passwd", 17, NULL, 0) == 0);
	CHECK(call(g, READLINK, REPLY(g, struct fentry)->nodeid, NULL, 0, NULL, 0) == 0 && g->reply == 11 && memcmp(g->out, "/etc/passwd", 11) == 0);
	CHECK(look(g, d, "nothing") == 0 && errno == ENOENT);
	CHECK(call(g, RMDIR, 1, NAMED("d"), NULL, 0) == ENOTEMPTY);
	CHECK(call(g, UNLINK, d, NAMED("link"), NULL, 0) == 0);
	CHECK(call(g, RMDIR, 1, NAMED("d"), NULL, 0) == 0 && access(host("d"), F_OK) != 0);
	CHECK(call(g, STATFS, 1, NULL, 0, NULL, 0) == 0 && g->reply == 80);
	CHECK(open_it(g, OPEN, c.entry.nodeid, O_RDONLY, &fh) == 0);
	CHECK(io(g, FSYNC, fh, 0, 0, NULL) == 0);
	struct { uint64_t fh, offset, length; uint32_t mode, padding; } grow = { fh, 0, 4096, 0, 0 };
	CHECK(call(g, FALLOCATE, c.entry.nodeid, &grow, sizeof(grow), NULL, 0) == EBADF);
	CHECK(open_it(g, OPEN, c.entry.nodeid, O_WRONLY, &grow.fh) == 0);
	CHECK(call(g, FALLOCATE, c.entry.nodeid, &grow, sizeof(grow), NULL, 0) == 0);
	CHECK(stat(host("f"), &st) == 0 && st.st_size == 4096);
	CHECK(io(g, WRITE, grow.fh, 0, 1, "x") == 0);
	struct { uint64_t fh, offset; uint32_t whence, padding; } seek = { fh, 0, 3, 0 };
	CHECK(call(g, LSEEK, c.entry.nodeid, &seek, sizeof(seek), NULL, 0) == 0 && *REPLY(g, uint64_t) == 0);
	seek.whence = 0;
	CHECK(call(g, LSEEK, c.entry.nodeid, &seek, sizeof(seek), NULL, 0) == EINVAL);
	CHECK(call(g, SYNCFS, 1, "\0\0\0\0\0\0\0", 8, NULL, 0) == 0);
	CHECK(call(g, 9999, 1, NULL, 0, NULL, 0) == ENOSYS);
	CHECK(call(g, FLUSH, 1, NULL, 0, NULL, 0) == 0);
	CHECK(call(g, ACCESS, c.entry.nodeid, "\4\0\0\0\0\0\0", 8, NULL, 0) == 0);
	CHECK(call(g, INTERRUPT, 1, "\0\0\0\0\0\0\0", 8, NULL, 0) == -1);
	guest_drop(g);
}

static bool
outside_as_it_was(void)
{
	char path[128], text[16] = "";
	struct dirent *d;
	int n = 0;
	FILE *f;
	DIR *dir = opendir(outside);

	while ((d = readdir(dir)) != NULL)
		n++;
	closedir(dir);
	snprintf(path, sizeof(path), "%s/secret", outside);
	f = fopen(path, "r");
	CHECK(f != NULL && fgets(text, sizeof(text), f) != NULL);
	fclose(f);
	return (n == 3 && strcmp(text, "secret") == 0);
}

static void
test_confined(void)
{
	struct guest *g = guest_new(&plain);
	static const char *const bad[] = { "", ".", "..", "../outside", "d/f", "/etc", "a/..", "/" };
	uint32_t made[4] = { S_IFCHR | 0666, 0x0103, 0, 0 };
	uint64_t link, d, fh;

	CHECK(symlink("../outside", host("link")) == 0 && symlink("../outside/secret", host("s")) == 0);
	CHECK(mkdir(host("d"), 0755) == 0);
	for (size_t i = 0; i < sizeof(bad) / sizeof(*bad); i++) {
		size_t n = strlen(bad[i]) + 1;

		if (i == 1 || i == 2)
			CHECK(look(g, 1, bad[i]) == 1);
		else
			CHECK(look(g, 1, bad[i]) == 0 && errno == EINVAL);
		CHECK(call(g, UNLINK, 1, bad[i], n, NULL, 0) == EINVAL && call(g, RMDIR, 1, bad[i], n, NULL, 0) == EINVAL);
		CHECK(call(g, MKDIR, 1, made, 8, bad[i], n) == EINVAL && call(g, CREATE, 1, made, 16, bad[i], n) == EINVAL);
		CHECK(rename_it(g, 1, "d", 1, bad[i], 0) == EINVAL && rename_it(g, 1, bad[i], 1, "x", 0) == EINVAL);
	}
	CHECK((d = look(g, 1, "d")) > 1 && look(g, d, ".") == d && look(g, d, "..") == 1);
	host_file("file", "x");
	CHECK(look(g, look(g, 1, "file"), ".") == 0 && errno == ENOTDIR);
	CHECK((link = look(g, 1, "link")) != 0 && S_ISLNK(REPLY(g, struct fentry)->attr.mode));
	CHECK(look(g, link, "secret") == 0 && errno == ENOTDIR);
	CHECK(open_it(g, OPENDIR, link, 0, &fh) == ENOTDIR && open_it(g, OPEN, link, 0, &fh) == ELOOP);
	CHECK(call(g, MKDIR, link, made, 8, NAMED("x")) == ENOTDIR);
	CHECK((link = look(g, 1, "s")) != 0 && open_it(g, OPEN, link, O_WRONLY, &fh) == ELOOP);
	CHECK(set(g, link, (struct fsetattr){ .valid = 8 }) == EINVAL);
	(void)set(g, link, (struct fsetattr){ .valid = 1, .mode = 0777 });
	CHECK(call(g, SETXATTR, link, "\1\0\0\0\0\0\0", 8, "user.a\0x", 8) == ENOTSUP);
	made[0] = O_RDWR;
	CHECK(call(g, CREATE, 1, made, 16, NAMED("s")) == ELOOP);

	/* The host puts a link where the guest knows a folder, and a folder where it knows a file. */
	CHECK((d = look(g, 1, "d")) != 0);
	CHECK(rename(host("d"), host("was-d")) == 0 && symlink("../outside", host("d")) == 0);
	CHECK(look(g, d, "secret") == 0 && errno == ESTALE);
	CHECK(call(g, MKDIR, d, made, 8, NAMED("x")) == ESTALE);
	CHECK(open_it(g, OPENDIR, d, 0, &fh) == ESTALE);
	host_file("plain", "x");
	CHECK((d = look(g, 1, "plain")) != 0);
	CHECK(rename(host("plain"), host("was")) == 0 && symlink("../outside/secret", host("plain")) == 0);
	CHECK(open_it(g, OPEN, d, O_RDWR, &fh) == ESTALE && set(g, d, (struct fsetattr){ .valid = 8 }) == ESTALE);
	CHECK(set(g, d, (struct fsetattr){ .valid = 1 }) == ESTALE);

	/* Devices, pipes that would block, and sockets */
	made[0] = S_IFCHR | 0666;
	CHECK(call(g, MKNOD, 1, made, 16, NAMED("dev")) == EPERM);
	made[0] = S_IFIFO | 0666;
	CHECK(call(g, MKNOD, 1, made, 16, NAMED("pipe")) == 0);
	CHECK(open_it(g, OPEN, REPLY(g, struct fentry)->nodeid, O_RDONLY, &fh) == ENOTSUP);
	made[0] = O_RDWR;
	CHECK(call(g, CREATE, 1, made, 16, NAMED("pipe")) != 0);

	/* ".." of the top says nothing about the host. */
	CHECK(open_it(g, OPENDIR, 1, 0, &fh) == 0);
	CHECK(io(g, READDIR, fh, 0, 4096, NULL) == 0);
	for (size_t at = 0; at < g->reply;) {
		struct fdirent *e = (void *)(g->out + at);
		struct stat st;

		CHECK(stat(top, &st) == 0);
		if (e->name[0] == '.')
			CHECK(e->ino == st.st_ino);
		at += (sizeof(*e) + e->namelen + 7) & ~7u;
	}
	CHECK(outside_as_it_was());
	guest_drop(g);
}

static void
test_names(void)
{
	struct guest *g = guest_new(&plain);
	uint64_t a, b, f, fh, id;
	struct fcreated c;
	struct fattr at;
	unsigned handles, nodes;
	uint32_t dir[2] = { 0755, 0 };

	CHECK(call(g, MKDIR, 1, dir, sizeof(dir), NAMED("a")) == 0);
	a = REPLY(g, struct fentry)->nodeid;
	CHECK(call(g, MKDIR, a, dir, sizeof(dir), NAMED("b")) == 0);
	b = REPLY(g, struct fentry)->nodeid;
	c = create(g, b, "f", 0644);
	f = c.entry.nodeid;
	release(g, RELEASE, c.open.fh);
	host_file("a/b/f", "12345");

	/* Everything below a folder moves with it. */
	CHECK(rename_it(g, 1, "a", 1, "moved", 0) == 0);
	CHECK(attr(g, f, &at) == 0 && at.size == 5);
	CHECK(open_it(g, OPEN, f, O_RDONLY, &fh) == 0);
	CHECK(io(g, READ, fh, 0, 10, NULL) == 0 && g->reply == 5);
	release(g, RELEASE, fh);
	CHECK(rename_it(g, a, "b", b, "x", 0) == EINVAL);
	CHECK(rename_it(g, a, "b", 1, "b", 1) == 0 && attr(g, f, &at) == 0);
	CHECK(rename_it(g, 1, "b", 1, "moved", 1) == EEXIST);
	CHECK(rename_it(g, 1, "b", 1, "moved", 2) == 0 && attr(g, f, &at) == 0 && access(host("moved/f"), F_OK) == 0);
	CHECK(rename_it(g, 1, "b", 1, "moved", 4) == EINVAL);

	/* A file with two names */
	CHECK(call(g, LINK, 1, &f, sizeof(f), NAMED("second")) == 0);
	CHECK(REPLY(g, struct fentry)->nodeid == f && REPLY(g, struct fentry)->attr.nlink == 2);
	CHECK(call(g, UNLINK, 1, NAMED("second"), NULL, 0) == 0);
	CHECK(attr(g, f, &at) == 0 && at.nlink == 1);
	CHECK(call(g, LINK, 1, &f, sizeof(f), NAMED("second")) == 0);
	CHECK(call(g, UNLINK, b, NAMED("f"), NULL, 0) == 0 && attr(g, f, &at) == 0);
	CHECK(call(g, LINK, 1, &a, sizeof(a), NAMED("third")) == EPERM);

	/* A file without a name lives on while it is open. */
	CHECK(open_it(g, OPEN, f, O_RDWR, &fh) == 0);
	CHECK(call(g, UNLINK, 1, NAMED("second"), NULL, 0) == 0);
	CHECK(attr(g, f, &at) == 0 && at.nlink == 0 && at.size == 5);
	CHECK(io(g, WRITE, fh, 5, 3, "678") == 0 && attr(g, f, &at) == 0 && at.size == 8);
	CHECK(set(g, f, (struct fsetattr){ .valid = 1 | 8 | 64, .mode = 0600, .size = 2, .fh = fh }) == 0);
	CHECK(REPLY(g, struct fattr_out)->attr.size == 2 && REPLY(g, struct fattr_out)->attr.mode == (S_IFREG | 0600));
	release(g, RELEASE, fh);
	CHECK(attr(g, f, &at) == ENOENT);

	/* Its number may come back for another file, which is not the old one. */
	for (int i = 0; i < 50; i++) {
		c = create(g, 1, "again", 0644);
		release(g, RELEASE, c.open.fh);
		CHECK(c.entry.nodeid != f);
		f = c.entry.nodeid;
		CHECK(call(g, UNLINK, 1, NAMED("again"), NULL, 0) == 0);
	}

	/* The host replaces a file, as editors do. */
	host_file("edit", "old");
	id = look(g, 1, "edit");
	host_file("edit.new", "newer");
	CHECK(rename(host("edit.new"), host("edit")) == 0);
	CHECK(attr(g, id, &at) == ESTALE && open_it(g, OPEN, id, O_RDONLY, &fh) == ESTALE);
	CHECK((f = look(g, 1, "edit")) != 0 && f != id && REPLY(g, struct fentry)->attr.size == 5);

	/* References: looked up twice, forgotten in two steps. */
	CHECK(look(g, 1, "edit") == f);
	fuse_server_count(g->fs, &handles, &nodes);
	uint64_t two = 1;
	struct { uint32_t count, dummy; uint64_t id, n, id2, n2; } batch = { 2, 0, f, 1000, 999999, 1 };
	CHECK(call(g, FORGET, f, &two, 8, NULL, 0) == -1 && attr(g, f, &at) == 0);
	CHECK(call(g, BATCH_FORGET, 0, &batch, sizeof(batch), NULL, 0) == -1 && attr(g, f, &at) == ESTALE);
	unsigned left;
	fuse_server_count(g->fs, &handles, &left);
	CHECK(left == nodes - 1);
	guest_drop(g);
}

static void
test_folders(void)
{
	enum { FILES = 3000 };
	struct guest *g = guest_new(&plain);
	static char seen[FILES];
	unsigned handles, nodes;
	uint64_t fh, d;
	char name[64];

	CHECK(mkdir(host("many"), 0755) == 0);
	for (int i = 0; i < FILES; i++) {
		snprintf(name, sizeof(name), "many/%d-a-name-of-some-length", i);
		host_file(name, "");
	}
	d = look(g, 1, "many");
	for (int plus = 0; plus < 2; plus++) {
		uint64_t off = 0;
		int n = 0;

		memset(seen, 0, sizeof(seen));
		CHECK(open_it(g, OPENDIR, d, 0, &fh) == 0);
		CHECK(io(g, READDIR, fh, 0, 30, NULL) == EINVAL);
		do {
			CHECK(io(g, plus ? READDIRPLUS : READDIR, fh, off, 4096, NULL) == 0 && g->reply <= 4096);
			for (size_t at = 0; at < g->reply;) {
				struct fentry *e = plus ? (void *)(g->out + at) : NULL;
				struct fdirent *de = (void *)(g->out + at + (plus ? sizeof(*e) : 0));
				int i = atoi(de->name);

				at += (plus ? sizeof(*e) : 0) + ((sizeof(*de) + de->namelen + 7) & ~7u);
				CHECK(de->off > off);
				off = de->off;
				if (de->name[0] == '.') {
					CHECK(!plus || e->nodeid == 0);
					continue;
				}
				CHECK(i >= 0 && i < FILES && !seen[i] && de->type == DT_REG);
				CHECK(!plus || (e->nodeid != 0 && e->attr.ino == de->ino));
				seen[i] = 1;
				n++;
				/* What was read already goes, and new files come. */
				if (!plus && i % 10 == 0) {
					snprintf(name, sizeof(name), "many/%d-a-name-of-some-length", i);
					CHECK(unlink(host(name)) == 0);
					snprintf(name, sizeof(name), "many/%d-new", i + FILES);
					host_file(name, "");
				}
			}
		} while (g->reply > 0);
		if (!plus) {
			CHECK(n == FILES);
			CHECK(system(NULL));
			for (int i = 0; i < FILES; i += 10) {
				snprintf(name, sizeof(name), "many/%d-new", i + FILES);
				CHECK(unlink(host(name)) == 0);
			}
		} else {
			CHECK(n == FILES - FILES / 10);
			fuse_server_count(g->fs, &handles, &nodes);
			CHECK(nodes == 1 + (unsigned)n);
		}
		release(g, RELEASEDIR, fh);
	}
	guest_drop(g);
}

static void
test_readonly(void)
{
	struct fuse_options o = { .readonly = true, .uid = 501, .gid = 20 };
	struct guest *g = guest_new(&o);
	uint32_t in[4] = { 0644, 0, 0, 0 };
	uint64_t f, fh;

	host_file("ro", "text");
	CHECK((f = look(g, 1, "ro")) != 0 && REPLY(g, struct fentry)->attr.uid == 501 && REPLY(g, struct fentry)->attr.gid == 20);
	CHECK(open_it(g, OPEN, f, O_RDWR, &fh) == EROFS && open_it(g, OPEN, f, O_WRONLY, &fh) == EROFS);
	CHECK(open_it(g, OPEN, f, O_RDONLY, &fh) == 0);
	CHECK(io(g, READ, fh, 0, 10, NULL) == 0 && g->reply == 4);
	CHECK(io(g, WRITE, fh, 0, 1, "x") == EROFS);
	CHECK(set(g, f, (struct fsetattr){ .valid = 8, .fh = fh }) == EROFS);
	CHECK(call(g, CREATE, 1, in, 16, NAMED("n")) == EROFS && call(g, MKDIR, 1, in, 8, NAMED("n")) == EROFS);
	CHECK(call(g, MKNOD, 1, in, 16, NAMED("n")) == EROFS && call(g, SYMLINK, 1, "n\0x", 4, NULL, 0) == EROFS);
	CHECK(call(g, UNLINK, 1, NAMED("ro"), NULL, 0) == EROFS && call(g, RMDIR, 1, NAMED("ro"), NULL, 0) == EROFS);
	CHECK(rename_it(g, 1, "ro", 1, "n", 0) == EROFS && call(g, LINK, 1, &f, 8, NAMED("n")) == EROFS);
	CHECK(call(g, SETXATTR, f, "\1\0\0\0\0\0\0", 8, "user.a\0x", 8) == EROFS && call(g, REMOVEXATTR, f, NAMED("user.a"), NULL, 0) == EROFS);
	CHECK(call(g, ACCESS, f, "\2\0\0\0\0\0\0", 8, NULL, 0) == EROFS);
	uint64_t grow[4] = { fh, 0, 4096, 0 };
	CHECK(call(g, FALLOCATE, f, grow, sizeof(grow), NULL, 0) == EROFS);
	guest_drop(g);
}

static void
test_xattrs(void)
{
	struct guest *g = guest_new(&plain);
	uint32_t in[2] = { 3, 0 }, get[2] = { 0, 0 };
	uint64_t f;

	host_file("x", "");
	f = look(g, 1, "x");
	if (setxattr(host("x"), "user.host", "h", 1, 0) != 0) {
		printf("  no attributes here, skipped\n");
		guest_drop(g);
		return;
	}
	CHECK(call(g, SETXATTR, f, in, 8, "user.a\0one", 10) == 0);
	CHECK(call(g, GETXATTR, f, get, 8, NAMED("user.a")) == 0 && g->reply == 8 && *REPLY(g, uint32_t) == 3);
	get[0] = 2;
	CHECK(call(g, GETXATTR, f, get, 8, NAMED("user.a")) == ERANGE);
	get[0] = 100;
	CHECK(call(g, GETXATTR, f, get, 8, NAMED("user.a")) == 0 && g->reply == 3 && memcmp(g->out, "one", 3) == 0);
	CHECK(call(g, GETXATTR, f, get, 8, NAMED("security.capability")) == ENODATA);
#ifndef __APPLE__
	CHECK(call(g, SETXATTR, f, in, 8, "trusted.a\0one", 13) == ENOTSUP);
#endif
	CHECK(call(g, LISTXATTR, f, get, 8, NULL, 0) == 0 && g->reply == 17);
	in[1] = 1;
	CHECK(call(g, SETXATTR, f, in, 8, "user.a\0two", 10) == EEXIST);
	in[0] = 4;
	CHECK(call(g, SETXATTR, f, in, 8, "user.a\0two", 10) == EINVAL);
	CHECK(call(g, REMOVEXATTR, f, NAMED("user.a"), NULL, 0) == 0);
	CHECK(call(g, GETXATTR, f, get, 8, NAMED("user.a")) == ENODATA);
	guest_drop(g);
}

/* Run as root, the VMM gives what the guest makes to whom the folder belongs. */
static void
test_owner(void)
{
	struct fcreated c;
	struct guest *g;
	struct stat st;

	if (geteuid() != 0)
		return;
	CHECK(chown(top, 1234, 1235) == 0);
	host_file("roots", "");
	g = guest_new(&plain);
	c = create(g, 1, "mine", 0600);
	CHECK(stat(host("mine"), &st) == 0 && st.st_uid == 1234 && st.st_gid == 1235 && (st.st_mode & 07777) == 0600);
	(void)c;
	CHECK(look(g, 1, "mine") != 0 && REPLY(g, struct fentry)->attr.uid == 0);
	CHECK(call(g, SYMLINK, 1, "l\0x", 4, NULL, 0) == 0 && lstat(host("l"), &st) == 0 && st.st_uid == 1234);
	CHECK(chown(top, 0, 0) == 0);
	guest_drop(g);
}

/* Any request cut short at any length, numbers that mean nothing, and no room for the answer. */
static void
test_nonsense(void)
{
	struct guest *g = guest_new(&plain);
	static uint8_t ff[200];
	struct fout head;
	uint64_t fh;

	memset(ff, 0xff, sizeof(ff));
	host_file("n", "");
	for (uint64_t node = 0; node < 3; node++)
		for (uint32_t op = 1; op < 60; op++)
			for (size_t len = 0; len < 120; len += op == INIT ? 200 : 1) {
				(void)look(g, 1, "n");
				(void)call(g, op, node, op == SYNCFS ? NULL : ff, op == SYNCFS ? 0 : len, NULL, 0);
				(void)call(g, op, node, NULL, 0, g->in, op == SYNCFS ? 0 : len);
			}
	struct finit in = { 7, 31, 0, 0 };
	CHECK(call(g, INIT, 0, &in, sizeof(in), NULL, 0) == 0);
	in.major = 8;
	CHECK(call(g, INIT, 0, &in, sizeof(in), NULL, 0) == 0 && REPLY(g, struct finit_out)->major == 7);
	in.major = 6;
	CHECK(call(g, INIT, 0, &in, sizeof(in), NULL, 0) == EPROTO);
	in = (struct finit){ 7, 12, 0, 0 };
	CHECK(call(g, INIT, 0, &in, sizeof(in), NULL, 0) == 0 && g->reply == 24);
	CHECK(open_it(g, OPENDIR, 1, 0, &fh) == 0 && io(g, READ, fh, 0, 10, NULL) == EBADF);

	struct fin h = { .len = sizeof(h), .opcode = STATFS, .nodeid = 1 };
	for (size_t room = 0; room < sizeof(head) + 80; room++) {
		struct iovec i = { &h, sizeof(h) }, o = { g->out, room };
		size_t n;

		head.error = 0;
		n = fuse_server_request(g->fs, &g->scratch, &i, 1, &o, 1);
		CHECK(n == (room < sizeof(head) ? 0 : sizeof(head)));
	}
	h.len = 1000000;
	h.opcode = LOOKUP;
	struct iovec i = { &h, sizeof(h) }, o = { g->out, 1000 };
	CHECK(fuse_server_request(g->fs, &g->scratch, &i, 1, &o, 1) == sizeof(head));
	CHECK(outside_as_it_was());
	guest_drop(g);
}

static void
test_most_files(void)
{
	struct guest *g = guest_new(&plain);
	static uint64_t fh[70000];
	uint64_t f;
	int n = 0, e, spare;

	host_file("open", "");
	f = look(g, 1, "open");
	while ((e = open_it(g, OPEN, f, O_RDONLY, &fh[n])) == 0)
		n++;
	CHECK(e == ENFILE && n > 100);
	/* The VMM itself can still open some. */
	CHECK((spare = open("/dev/null", O_RDONLY)) >= 0);
	close(spare);
	release(g, RELEASE, fh[5]);
	CHECK(open_it(g, OPEN, f, O_RDONLY, &fh[5]) == 0);
	CHECK(open_it(g, OPEN, f, O_RDONLY, &fh[n]) == ENFILE);
	printf("  %d open files\n", n);
	guest_drop(g);
}

/* Several threads of the guest in the same few names, while the host moves things as well */
static struct fuse_server *shared;

static void *
wild_thread(void *arg)
{
	struct guest *g = guest_on(shared);
	uint32_t x = (uint32_t)(uintptr_t)arg * 7919 + 1;
	uint64_t known[8] = { 1, 1, 1, 1, 1, 1, 1, 1 }, fh[4] = { 0 };
	uint32_t dir[2] = { 0755, 0 }, made[4] = { O_RDWR, 0644, 0, 0 };

	for (int i = 0; i < 40000 / SCALE; i++) {
		x ^= x << 13; x ^= x >> 17; x ^= x << 5;
		const char *name = (const char *[]){ "a", "b", "c", "d" }[x >> 8 & 3], *other = (const char *[]){ "a", "b", "c", "d" }[x >> 10 & 3];
		uint64_t node = known[x >> 12 & 7], to = known[x >> 15 & 7], got;
		int at = x >> 18 & 7, h = x >> 21 & 3;

		switch (x >> 24 & 15) {
		case 0: case 1: case 2:
			if ((got = look(g, node, name)) != 0)
				known[at] = got;
			break;
		case 3: case 4:
			if (call(g, MKDIR, node, dir, sizeof(dir), name, 2) == 0)
				known[at] = REPLY(g, struct fentry)->nodeid;
			break;
		case 5:
			if (call(g, CREATE, node, made, sizeof(made), name, 2) == 0) {
				struct fcreated c = *REPLY(g, struct fcreated);

				known[at] = c.entry.nodeid;
				if (fh[h] != 0)
					release(g, RELEASE, fh[h]);
				fh[h] = c.open.fh;
			}
			break;
		case 6: (void)call(g, UNLINK, node, name, 2, NULL, 0); break;
		case 7: (void)call(g, RMDIR, node, name, 2, NULL, 0); break;
		case 8: case 9: (void)rename_it(g, node, name, to, other, x >> 28 & 3 & (x >> 30)); break;
		case 10: (void)call(g, LINK, node, &to, 8, name, 2); break;
		case 11: if (fh[h] != 0) (void)io(g, x & 1 ? READ : WRITE, fh[h], x & 1023, 100, x & 1 ? NULL : g->in); break;
		case 12: { struct fattr a; (void)attr(g, node, &a); break; }
		case 13: { uint64_t one = 1; (void)call(g, FORGET, node, &one, 8, NULL, 0); break; }
		case 14: {
			uint64_t d;

			if (open_it(g, OPENDIR, node, 0, &d) == 0) {
				(void)io(g, READDIRPLUS, d, 0, 4096, NULL);
				release(g, RELEASEDIR, d);
			}
			break;
		}
		case 15:
			if (arg == NULL) {
				char from[8], onto[8];

				snprintf(from, sizeof(from), "%s/%s", name, other);
				snprintf(onto, sizeof(onto), "%s/%s", other, name);
				(void)rename(host(x & 1 ? from : name), host(x & 1 ? name : onto));
			}
			break;
		}
	}
	free(g);
	return (NULL);
}

static void
test_threads(void)
{
	struct guest *g = guest_new(&plain);
	pthread_t t[6];

	shared = g->fs;
	for (size_t i = 0; i < 6; i++)
		CHECK(pthread_create(&t[i], NULL, wild_thread, (void *)i) == 0);
	for (size_t i = 0; i < 6; i++)
		pthread_join(t[i], NULL);
	CHECK(outside_as_it_was());
	guest_drop(g);
}

/* --- as a device --- */

enum { SLOTS = 64, ROOM = 65536 };
struct slot { uint64_t gpa; bool done; uint32_t len; };

static struct vm_dev *dev;
static struct gvq q[2];
static struct slot slots[SLOTS + 1];

static void
driver_start(enum irq_mode mode)
{
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	vm_irq_mode(dev, mode);
	vio_write(dev, VTCFG_R_STATUS, 1, 3);
	for (int i = 0; i < 2; i++)
		gvq_setup(&q[i], dev, i);
	vio_write(dev, VTCFG_R_STATUS, 1, 7);
}

/* Puts one request into a queue; its header and arguments apart from its data */
static void
queue_request(struct gvq *to, struct slot *s, uint32_t op, uint64_t node, const void *arg, size_t arg_len, uint32_t room)
{
	struct fin h = { .len = (uint32_t)(sizeof(h) + arg_len), .opcode = op, .unique = (uint64_t)(s - slots) + 1, .nodeid = node };
	struct gseg seg[4] = { { s->gpa, sizeof(h), false }, { s->gpa + 64, (uint32_t)arg_len, false },
		{ s->gpa + 4096, sizeof(struct fout), true }, { s->gpa + 8192, room, true } };

	memcpy(vm_ram + s->gpa, &h, sizeof(h));
	memcpy(vm_ram + s->gpa + 64, arg, arg_len);
	memset(vm_ram + s->gpa + 4096, 0xee, sizeof(struct fout));
	s->done = false;
	CHECK(gvq_add(to, seg, room > 0 ? 4 : 2, s));
}

static void
collect(struct gvq *from, int want)
{
	struct slot *s;
	uint32_t len;

	while (want > 0) {
		while ((s = gvq_get(from, &len)) != NULL) {
			s->len = len;
			s->done = true;
			want--;
		}
		if (want > 0 && !gvq_pending(from))
			CHECK(vm_irq_wait(dev));
	}
}

static struct fout *head_of(struct slot *s) { return ((void *)(vm_ram + s->gpa + 4096)); }
static void *data_of(struct slot *s) { return (vm_ram + s->gpa + 8192); }

static int
ask(struct slot *s, uint32_t op, uint64_t node, const void *arg, size_t arg_len, uint32_t room)
{
	queue_request(&q[1], s, op, node, arg, arg_len, room);
	gvq_kick(&q[1]);
	collect(&q[1], 1);
	CHECK(s->done && head_of(s)->unique == (uint64_t)(s - slots) + 1 && head_of(s)->len == s->len);
	return (-head_of(s)->error);
}

static void
test_device(enum irq_mode mode)
{
	struct finit init = { 7, 31, 1 << 17, ~0u };
	struct slot *s = &slots[0];
	uint32_t in[2] = { O_RDONLY, 0 };
	struct fio rd = { .size = 4096 };
	uint64_t node, one = 1;

	driver_start(mode);
	CHECK(ask(s, INIT, 0, &init, sizeof(init), 64) == 0 && ((struct finit_out *)data_of(s))->major == 7);
	CHECK(ask(s, LOOKUP, 1, "data", 5, sizeof(struct fentry)) == 0);
	node = ((struct fentry *)data_of(s))->nodeid;
	CHECK(ask(s, OPEN, node, in, sizeof(in), sizeof(struct fopen_out)) == 0);
	rd.fh = ((struct fopen_out *)data_of(s))->fh;
	for (int round = 0; round < 200 / SCALE; round++) {
		for (int i = 0; i < SLOTS; i++) {
			rd.offset = (uint64_t)(uint32_t)rand() % (4 << 20);
			rd.size = 1 + (uint32_t)rand() % ROOM;
			queue_request(&q[1], &slots[i], READ, node, &rd, sizeof(rd), rd.size);
			memcpy(vm_ram + slots[i].gpa + 1024, &rd, sizeof(rd));
			if (rand() % 4 == 0)
				gvq_kick(&q[1]);
		}
		gvq_kick(&q[1]);
		queue_request(&q[0], &slots[SLOTS], FORGET, node, &one, 8, 0);
		gvq_kick(&q[0]);
		collect(&q[1], SLOTS);
		collect(&q[0], 1);
		CHECK(slots[SLOTS].len == 0);
		for (int i = 0; i < SLOTS; i++) {
			memcpy(&rd, vm_ram + slots[i].gpa + 1024, sizeof(rd));
			CHECK(slots[i].done && head_of(&slots[i])->error == 0 && slots[i].len == rd.size + sizeof(struct fout));
			CHECK(pattern_ok(9, rd.offset, data_of(&slots[i]), rd.size));
		}
		CHECK(ask(s, LOOKUP, 1, "data", 5, sizeof(struct fentry)) == 0 && ((struct fentry *)data_of(s))->nodeid == node);
	}
}

/* The guest starts again in the middle of requests: nothing may be written to its memory after that. */
static void
test_reset(void)
{
	struct finit init = { 7, 31, 1 << 17, ~0u };
	uint32_t in[2] = { O_RDONLY, 0 };
	struct fio rd = { .size = ROOM };

	for (int round = 0; round < 200 / SCALE; round++) {
		uint64_t node;

		driver_start(IRQ_MSI);
		CHECK(ask(&slots[0], INIT, 0, &init, sizeof(init), 64) == 0);
		CHECK(ask(&slots[0], LOOKUP, 1, "data", 5, sizeof(struct fentry)) == 0);
		node = ((struct fentry *)data_of(&slots[0]))->nodeid;
		CHECK(ask(&slots[0], OPEN, node, in, sizeof(in), sizeof(struct fopen_out)) == 0);
		rd.fh = ((struct fopen_out *)data_of(&slots[0]))->fh;
		for (int i = 0; i < SLOTS; i++)
			queue_request(&q[1], &slots[i], READ, node, &rd, sizeof(rd), ROOM);
		gvq_kick(&q[1]);
		usleep((useconds_t)rand() % 300);
		vio_write(dev, VTCFG_R_STATUS, 1, 0);
		for (int i = 0; i < SLOTS; i++)
			memset(data_of(&slots[i]), 0x5a, ROOM);
		usleep(500);
		for (int i = 0; i < SLOTS; i++)
			for (int k = 0; k < ROOM; k += 64)
				CHECK(((uint8_t *)data_of(&slots[i]))[k] == 0x5a);
		memset(q[0].token, 0, q[0].size * sizeof(void *));
		memset(q[1].token, 0, q[1].size * sizeof(void *));
	}
}

static void
test_options(void)
{
	static const char *const bad[] = { "", "tag=a", "path=/tmp", "tag=,path=/tmp", "tag=a,path=", "tag=a,rw,path=/tmp",
		"tag=a,uid=x,path=/tmp", "tag=a,uid=-1,path=/tmp", "tag=a,path=/nowhere/at/all", "tag=a,path=/etc/passwd",
		"tag=0123456789012345678901234567890123456,path=/tmp" };
	char opts[256];

	for (size_t i = 0; i < sizeof(bad) / sizeof(*bad); i++)
		CHECK(vm_add_device(DEVICE(test_pci_de_vfs), bad[i]) == NULL);
	CHECK(mkdir(host("a,b"), 0755) == 0);
	snprintf(opts, sizeof(opts), "ro,uid=501,gid=20,cache=0,tag=012345678901234567890123456789012345,path=%s", host("a,b"));
	CHECK(vm_add_device(DEVICE(test_pci_de_vfs), opts) != NULL);
}

static void
with_folder(const char *name, void (*test)(void))
{
	double start = now_s();

	folder_new();
	test();
	folder_drop();
	printf("%-34s %.2f s\n", name, now_s() - start);
}
#define FOLDER(t) with_folder(#t, t)

/* --- changes on the host, for a guest that never looks --- */

const char *uvm_vsock_dir(uint32_t *cid);
static char agent_dir[64];

const char *
uvm_vsock_dir(uint32_t *cid)
{
	*cid = 3;
	return (agent_dir[0] == '\0' ? NULL : agent_dir);
}

struct agent {
	int fd;
	char text[1 << 21];
	size_t len;
	const char *answer;	/* with the frame's type first; NULL hangs up */
};

/* Takes the next request; false if none comes for a while. */
static bool
agent_asked(struct agent *a, int ms)
{
	struct pollfd p = { .fd = a->fd, .events = POLLIN };
	uint8_t head[18 + 5], answer[5 + 64] = { 0 };
	size_t n = 0;
	int fd;

	if (poll(&p, 1, ms) != 1)
		return (false);
	CHECK((fd = accept(a->fd, NULL, NULL)) >= 0);
	CHECK(recv(fd, head, sizeof(head), MSG_WAITALL) == sizeof(head) && memcmp(head, "00000003.00001b9e\n\1", 19) == 0);
	a->len = (size_t)head[19] << 24 | (size_t)head[20] << 16 | (size_t)head[21] << 8 | head[22];
	CHECK(a->len < sizeof(a->text));
	for (ssize_t got; n < a->len; n += (size_t)got)
		CHECK((got = recv(fd, a->text + n, a->len - n, 0)) > 0);
	a->text[a->len] = '\0';
	if (a->answer != NULL) {
		answer[0] = (uint8_t)a->answer[0];
		answer[4] = (uint8_t)strlen(a->answer + 1);
		memcpy(answer + 5, a->answer + 1, answer[4]);
		CHECK(write(fd, answer, 5u + answer[4]) == 5 + answer[4]);
	}
	close(fd);
	return (true);
}

static bool settled;

static void *
settler(void *arg)
{
	struct guest *g = guest_on(arg);

	CHECK(look(g, 1, ".uvm-settle:1f") == 0 && errno == ENOENT);
	CHECK(call(g, STATFS, 1, NULL, 0, NULL, 0) == 0);
	free(g);
	__atomic_store_n(&settled, true, __ATOMIC_SEQ_CST);
	return (NULL);
}

static void
test_watch(void)
{
	static struct agent a = { .answer = "\12{\"refreshed\":1}" };
	struct finit in = { 7, 36, 16384, 0x60000000 };
	struct sockaddr_un addr = { .sun_family = AF_UNIX };
	struct share_watch *w = share_watch_new(top);
	struct fuse_options o = { .cache_ms = 100, .never_looks = share_watch_begin, .settle = share_watch_settle, .arg = w };
	struct fuse_server *fs = fuse_server_open(top, &o);
	struct guest *g = guest_on(fs);
	char start[128], want[512], name[32];
	struct stat st, before;
	pthread_t asker;
	uint64_t d, fh;
	int count = 0;

	strcpy(agent_dir, "/tmp/agentXXXXXX");
	CHECK(w != NULL && fs != NULL && mkdtemp(agent_dir) != NULL && stat(top, &st) == 0);
	snprintf(addr.sun_path, sizeof(addr.sun_path), "%s/connect", agent_dir);
	CHECK((a.fd = socket(AF_UNIX, SOCK_STREAM, 0)) >= 0 && bind(a.fd, (struct sockaddr *)&addr, sizeof(addr)) == 0 && listen(a.fd, 8) == 0);
	share_watch_serves(w, fs);
	snprintf(start, sizeof(start), "{\"op\":\"refresh\",\"top\":\"%llu\",\"names\":[", (unsigned long long)st.st_ino);

	CHECK(call(g, INIT, 0, &in, sizeof(in), NULL, 0) == 0 && call(g, INIT, 0, &in, sizeof(in), NULL, 0) == 0);
	host_file("f", "x");
	host_file("never seen", "x");
	CHECK(mkdir(host("d"), 0755) == 0);
	host_file("d/a \"b\"\n", "x");
	CHECK(look(g, 1, "f") != 0 && (d = look(g, 1, "d")) != 0 && look(g, d, "a \"b\"\n") != 0);

	/* What a read() or mmap() does to the access time isn't worth a change on the host. */
	CHECK(stat(host("f"), &before) == 0);
	CHECK(set(g, look(g, 1, "f"), (struct fsetattr){ .valid = 1 << 4, .atime = 1000 }) == 0);
	CHECK(stat(host("f"), &st) == 0 && st.st_atime == before.st_atime && st.st_atime != 1000);
	CHECK(set(g, look(g, 1, "f"), (struct fsetattr){ .valid = 3 << 4, .atime = 1000, .mtime = 2000 }) == 0);
	CHECK(stat(host("f"), &st) == 0 && st.st_atime == 1000 && st.st_mtime == 2000);

	/* Only what the guest knows, in one request for what came together, or at least in this order */
	share_watch_changed(w, "never seen");
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000));
	snprintf(want, sizeof(want), "%s\"f\"]}", start);
	CHECK(strcmp(a.text, want) == 0);
	share_watch_changed(w, "f/x");
	share_watch_changed(w, "d/never");
	share_watch_changed(w, "never/a");
	CHECK(!agent_asked(&a, 100));
	CHECK(unlink(host("d/a \"b\"\n")) == 0);
	share_watch_changed(w, "d/a \"b\"\n");
	CHECK(agent_asked(&a, 5000));
	snprintf(want, sizeof(want), "%s\"d/a \\\"b\\\"\\u000a\"]}", start);
	CHECK(strcmp(a.text, want) == 0);

	/* A Mac's disk takes these for the same, and names them as they were first written. */
	share_watch_changed(w, "F");
	CHECK(agent_asked(&a, 5000));
	snprintf(want, sizeof(want), "%s\"f\"]}", start);
	CHECK(strcmp(a.text, want) == 0);
	host_file("d/Foo.h", "x");
	host_file("d/foo.h", "x");
	CHECK(look(g, d, "Foo.h") != 0 && look(g, d, "foo.h") != 0);
	share_watch_changed(w, "D/foo.h");
	CHECK(agent_asked(&a, 5000));
	snprintf(want, sizeof(want), "%s\"d/Foo.h\",\"d/foo.h\"]}", start);
	CHECK(strcmp(a.text, want) == 0 && unlink(host("d/Foo.h")) == 0);
	unlink(host("d/foo.h"));
	host_file("Case", "x");
	CHECK((fh = look(g, 1, "Case")) != 0 && rename(host("Case"), host("case")) == 0 && look(g, 1, "case") == fh);
	share_watch_changed(w, "case");
	CHECK(agent_asked(&a, 5000));
	snprintf(want, sizeof(want), "%s\"Case\",\"case\"]}", start);
	CHECK(strcmp(a.text, want) == 0);
	CHECK(call(g, GETATTR, fh, NULL, 0, NULL, 0) == ENOENT && look(g, 1, "case") != fh && call(g, GETATTR, fh, NULL, 0, NULL, 0) == ENOENT);
	look(g, 1, "Case");
	CHECK(call(g, GETATTR, fh, NULL, 0, NULL, 0) == 0 && unlink(host("case")) == 0);

	/* The host's events were lost. */
	share_watch_changed(w, NULL);
	CHECK(agent_asked(&a, 5000));
	CHECK(strstr(a.text, "\"f\"") != NULL && strstr(a.text, "\"d/a ") != NULL && strstr(a.text, "\"d\"") == NULL && strstr(a.text, "seen") == NULL);

	/* From then on the file is gone until it is looked up again, and then a new one; the old number still works. */
	d = look(g, 1, "f");
	CHECK(look(g, 1, "f") == d);
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000) && call(g, GETATTR, d, NULL, 0, NULL, 0) == ENOENT);
	CHECK((fh = look(g, 1, "f")) != d && fh != 0 && look(g, 1, "f") == fh && call(g, GETATTR, d, NULL, 0, NULL, 0) == 0);

	/* Until it learns of another file by the name, it can open and read the old one. */
	d = look(g, 1, "f");
	CHECK(open_it(g, OPEN, d, O_RDWR, &fh) == 0);
	release(g, RELEASE, fh);
	host_file("new", "the new one");
	CHECK(rename(host("new"), host("f")) == 0);
	CHECK(call(g, GETATTR, d, NULL, 0, NULL, 0) == 0 && REPLY(g, struct fattr_out)->attr.size == 1);
	CHECK(open_it(g, OPEN, d, O_RDWR, &fh) == ESTALE && open_it(g, OPEN, d, O_RDONLY, &fh) == 0);
	CHECK(io(g, READ, fh, 0, 100, NULL) == 0 && g->reply == 1 && g->out[0] == 'x');
	release(g, RELEASE, fh);
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000) && look(g, 1, "f") != d);
	CHECK(open_it(g, OPEN, d, O_RDONLY, &fh) == 0);
	release(g, RELEASE, fh);
	for (count = 0; count < 50 && open_it(g, OPEN, d, O_RDONLY, &fh) == 0; count++, usleep(100000))
		release(g, RELEASE, fh);
	CHECK(count > 5 && count < 50 && call(g, GETATTR, d, NULL, 0, NULL, 0) == ENOENT);

	/* Nor does it matter if the host replaces the file twice before the guest opens it again. */
	CHECK(open_it(g, OPEN, d = look(g, 1, "f"), O_RDONLY, &fh) == 0);
	release(g, RELEASE, fh);
	host_file("new", "second");
	CHECK(rename(host("new"), host("f")) == 0);
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000) && (d = look(g, 1, "f")) != 0);
	host_file("new", "third");
	CHECK(rename(host("new"), host("f")) == 0 && open_it(g, OPEN, d, O_RDONLY, &fh) == 0);
	CHECK(io(g, READ, fh, 0, 100, NULL) == 0 && g->reply == 6 && memcmp(g->out, "second", 6) == 0);
	release(g, RELEASE, fh);

	/* What the guest removes isn't kept. */
	host_file("big", "x");
	CHECK(open_it(g, OPEN, d = look(g, 1, "big"), O_RDONLY, &fh) == 0);
	release(g, RELEASE, fh);
	CHECK(call(g, UNLINK, 1, NAMED("big"), NULL, 0) == 0 && open_it(g, OPEN, d, O_RDONLY, &fh) != 0);
	for (int i = 0; i < 600; i++) {
		snprintf(name, sizeof(name), "k%d", i);
		host_file(name, "");
		CHECK(open_it(g, OPEN, look(g, 1, name), O_RDONLY, &fh) == 0);
		release(g, RELEASE, fh);
		CHECK(unlink(host(name)) == 0);
	}
	CHECK((count = open("/dev/null", O_RDONLY)) >= 0 && count < 500);
	close(count);
	count = 0;

	/* What is open keeps its name, unless that leads to another file now. */
	CHECK(open_it(g, OPEN, d = look(g, 1, "f"), O_RDONLY, &fh) == 0);
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000) && strstr(a.text, "\"contents\":[\"f\"]}") != NULL && strstr(a.text, "names") == NULL);
	host_file("new", "y");
	CHECK(rename(host("new"), host("f")) == 0);
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000) && strstr(a.text, "\"names\":[\"f\"]}") != NULL);
	/* The program that has the old file open keeps it. */
	CHECK(call(g, GETATTR, d, NULL, 0, NULL, 0) == ENOENT && look(g, 1, "f") != d);
	CHECK(call(g, GETATTR, d, NULL, 0, NULL, 0) == 0 && REPLY(g, struct fattr_out)->attr.size == 5);
	CHECK(rmdir(host("d")) == 0);
	host_file("d", "a file now");
	share_watch_changed(w, "d");
	CHECK(agent_asked(&a, 5000) && strstr(a.text, "\"names\":[\"d\"]}") != NULL);
	CHECK(look(g, 1, "f") != 0 && !agent_asked(&a, 100));

	/* statfs() comes back once the agent has answered. */
	share_watch_changed(w, "f");
	CHECK(call(g, STATFS, 1, NULL, 0, NULL, 0) == 0);
	CHECK(pthread_create(&asker, NULL, settler, fs) == 0);
	msleep(100);
	CHECK(!__atomic_load_n(&settled, __ATOMIC_SEQ_CST) && agent_asked(&a, 5000));
	CHECK(pthread_join(asker, NULL) == 0 && __atomic_load_n(&settled, __ATOMIC_SEQ_CST));

	/* More than one request holds */
	for (int i = 0; i < 9000; i++) {
		snprintf(name, sizeof(name), "n%0*d", 28, i);
		host_file(name, "");
		CHECK(look(g, 1, name) != 0);
	}
	for (int i = 0; i < 9000; i++) {
		snprintf(name, sizeof(name), "n%0*d", 28, i);
		share_watch_changed(w, name);
	}
	while (count < 9000) {
		CHECK(agent_asked(&a, 5000));
		CHECK(memcmp(a.text, start, strlen(start)) == 0 && strcmp(a.text + a.len - 2, "]}") == 0);
		for (const char *p = a.text; (p = strstr(p, "\"n0")) != NULL; p++)
			count++;
	}
	CHECK(count == 9000 && !agent_asked(&a, 100));

	/* No answer is tried again, an agent that can't is left alone. */
	a.answer = NULL;
	share_watch_changed(w, "f");
	CHECK(agent_asked(&a, 5000) && agent_asked(&a, 5000));
	a.answer = "\10unknown op refresh";
	CHECK(agent_asked(&a, 5000));
	share_watch_changed(w, "f");
	CHECK(!agent_asked(&a, 300));

	close(a.fd);
	unlink(addr.sun_path);
	rmdir(agent_dir);
	agent_dir[0] = '\0';
	free(g);
}

static uint64_t
attr_valid(struct guest *g, uint64_t node)
{
	CHECK(call(g, GETATTR, node, NULL, 0, NULL, 0) == 0);
	return (REPLY(g, struct fattr_out)->valid);
}

static void
test_hold(void)
{
	struct finit mac = { 7, 36, 16384, 0x60000000 };
	struct fuse_options o = { .cache_ms = 100, .hold_ms = 1000 };
	struct fuse_server *fs = fuse_server_open(top, &o);
	struct guest *g = guest_on(fs);
	unsigned wait = 0;
	uint64_t d, f;

	CHECK(call(g, INIT, 0, &mac, sizeof(mac), NULL, 0) == 0);
	host_file("f", "x");
	CHECK(mkdir(host("d"), 0755) == 0);
	CHECK((d = look(g, 1, "d")) != 0 && attr_valid(g, d) == 0 && attr_valid(g, 1) == 0);
	CHECK((f = look(g, 1, "f")) != 0 && attr_valid(g, f) == 1);
	CHECK(fuse_server_stale(fs, "d", &wait) == FUSE_STALE_NOTHING && fuse_server_stale(fs, "never", &wait) == FUSE_STALE_NOTHING && wait == 0);

	/* A change on the host: the guest has to look again as soon as what it was told no longer holds. */
	CHECK(fuse_server_stale(fs, "f", &wait) == FUSE_STALE_NAME && wait > 500 && wait <= 1000);
	CHECK(call(g, GETATTR, f, NULL, 0, NULL, 0) == ENOENT && (f = look(g, 1, "f")) != 0 && attr_valid(g, f) == 1);

	/* Two names, or two ways to one */
	CHECK(look(g, 1, "f") == f && attr_valid(g, f) == 0);
	host_file("a", "x");
	CHECK(link(host("a"), host("b")) == 0 && (f = look(g, 1, "a")) != 0 && attr_valid(g, f) == 0);
	free(g);
}

int
main(void)
{
	static uint8_t data[(4 << 20) + ROOM];
	char opts[256];
	int fd;

	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(300);
	umask(022);
	FOLDER(test_files);
	FOLDER(test_confined);
	FOLDER(test_names);
	FOLDER(test_folders);
	FOLDER(test_readonly);
	FOLDER(test_xattrs);
	FOLDER(test_owner);
	FOLDER(test_nonsense);
	FOLDER(test_threads);
	FOLDER(test_options);
	FOLDER(test_watch);
	FOLDER(test_hold);

	folder_new();
	pattern(9, 0, data, sizeof(data));
	CHECK((fd = open(host("data"), O_WRONLY | O_CREAT, 0644)) >= 0 && write(fd, data, sizeof(data)) == sizeof(data));
	close(fd);
	snprintf(opts, sizeof(opts), "tag=share,path=%s", top);
	CHECK((dev = vm_add_device(DEVICE(test_pci_de_vfs), opts)) != NULL);
	CHECK(vio_read(dev, VTCFG_R_CFG0, 4) == 0x72616873 && vio_read(dev, VTCFG_R_CFG0 + 4, 4) == 'e' && vio_read(dev, VTCFG_R_CFG0 + 36, 4) == 1);
	for (int i = 0; i <= SLOTS; i++)
		slots[i].gpa = vm_alloc(8192 + ROOM);
	RUN(test_device(IRQ_MSI));
	RUN(test_device(IRQ_INTX));
	RUN(test_device(IRQ_MSIX));
	RUN(test_reset());
	folder_drop();
	/* Takes most of the files that this process can open. */
	FOLDER(test_most_files);
	return (0);
}

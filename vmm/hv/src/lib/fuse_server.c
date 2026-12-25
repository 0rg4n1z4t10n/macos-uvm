/*
 * The host's side of a shared folder: the FUSE protocol, version 7, as Linux and macOS guests speak it over virtio-fs.
 *
 * The guest is not trusted. It names files by numbers that are only looked up here, and by single names below a folder it
 * already knows. Every path starts at the shared folder, holds no ".." and is opened without following any symbolic link,
 * so links are the guest's to resolve and nothing outside the folder can be reached through one.
 *
 * Everything happens as the user who runs the VMM. That user's files belong to one user in the guest (root unless told
 * otherwise); a change of owner is accepted and has no effect.
 *
 * A file is known by its device and inode number, and found again by the names it was last seen under, so no descriptor is
 * kept for a file that isn't open. If the host moves one, the guest gets ENOENT or ESTALE and looks again.
 */

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/queue.h>
#include <sys/resource.h>
#include <sys/stat.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif
#include <sys/statvfs.h>
#include <sys/xattr.h>
#include <time.h>
#include <unistd.h>
#include <xhyve/fuse_server.h>
#include <xhyve/pci_emul.h>
#include <xhyve/support/misc.h>
#include <xhyve/virtio.h>
#ifdef __linux__
#include <linux/openat2.h>
#include <sys/syscall.h>
#endif

/* --- the protocol, whose numbers are Linux's on every host --- */

enum {
	FUSE_LOOKUP = 1, FUSE_FORGET = 2, FUSE_GETATTR = 3, FUSE_SETATTR = 4, FUSE_READLINK = 5, FUSE_SYMLINK = 6,
	FUSE_MKNOD = 8, FUSE_MKDIR = 9, FUSE_UNLINK = 10, FUSE_RMDIR = 11, FUSE_RENAME = 12, FUSE_LINK = 13,
	FUSE_OPEN = 14, FUSE_READ = 15, FUSE_WRITE = 16, FUSE_STATFS = 17, FUSE_RELEASE = 18, FUSE_FSYNC = 20,
	FUSE_SETXATTR = 21, FUSE_GETXATTR = 22, FUSE_LISTXATTR = 23, FUSE_REMOVEXATTR = 24, FUSE_FLUSH = 25,
	FUSE_INIT = 26, FUSE_OPENDIR = 27, FUSE_READDIR = 28, FUSE_RELEASEDIR = 29, FUSE_FSYNCDIR = 30, FUSE_ACCESS = 34,
	FUSE_CREATE = 35, FUSE_INTERRUPT = 36, FUSE_DESTROY = 38, FUSE_BATCH_FORGET = 42, FUSE_FALLOCATE = 43,
	FUSE_READDIRPLUS = 44, FUSE_RENAME2 = 45, FUSE_LSEEK = 46, FUSE_SYNCFS = 50,
};

#define FUSE_MAJOR 7
#define FUSE_MINOR 31
#define FUSE_LEAST_MINOR 12
#define FUSE_ROOT 1

#define INIT_ASYNC_READ		(1u << 0)
#define INIT_BIG_WRITES		(1u << 5)
#define INIT_AUTO_INVAL_DATA	(1u << 12)
#define INIT_READDIRPLUS	(1u << 13)
#define INIT_READDIRPLUS_AUTO	(1u << 14)
#define INIT_ASYNC_DIO		(1u << 15)
#define INIT_PARALLEL_DIROPS	(1u << 18)
#define INIT_MAX_PAGES		(1u << 22)
#define INIT_FLAGS (INIT_ASYNC_READ | INIT_BIG_WRITES | INIT_AUTO_INVAL_DATA | INIT_READDIRPLUS | INIT_READDIRPLUS_AUTO | \
	INIT_ASYNC_DIO | INIT_PARALLEL_DIROPS | INIT_MAX_PAGES)
#define MAX_WRITE (1u << 20)
/* macOS writes as much at once, and its driver can't pass on more than 124 pages. */
#define BEST_SIZE (1u << 18)

#define SET_MODE	(1u << 0)
#define SET_SIZE	(1u << 3)
#define SET_ATIME	(1u << 4)
#define SET_MTIME	(1u << 5)
#define SET_FH		(1u << 6)
#define SET_ATIME_NOW	(1u << 7)
#define SET_MTIME_NOW	(1u << 8)

#define GETATTR_FH	(1u << 0)
#define OPEN_KEEP_CACHE	(1u << 1)
#define GUEST_ACCMODE	3u
#define GUEST_EXCL	0x80u
#define GUEST_RENAME_NOREPLACE	1u
#define GUEST_RENAME_EXCHANGE	2u
#define GUEST_SEEK_DATA	3u
#define GUEST_SEEK_HOLE	4u
#define FSYNC_DATA	1u

struct in_header { uint32_t len, opcode; uint64_t unique, nodeid; uint32_t uid, gid, pid, padding; };
struct out_header { uint32_t len; int32_t error; uint64_t unique; };
struct attr {
	uint64_t ino, size, blocks, atime, mtime, ctime;
	uint32_t atimensec, mtimensec, ctimensec, mode, nlink, uid, gid, rdev, blksize, flags;
};
struct entry_out { uint64_t nodeid, generation, entry_valid, attr_valid; uint32_t entry_nsec, attr_nsec; struct attr attr; };
struct attr_out { uint64_t valid; uint32_t nsec, dummy; struct attr attr; };
struct open_out { uint64_t fh; uint32_t flags, padding; };
struct statfs_out { uint64_t blocks, bfree, bavail, files, ffree; uint32_t bsize, namelen, frsize, padding, spare[6]; };
struct dirent_out { uint64_t ino, off; uint32_t namelen, type; };
struct init_in { uint32_t major, minor, max_readahead, flags; };
struct init_out {
	uint32_t major, minor, max_readahead, flags;
	uint16_t max_background, congestion_threshold;
	uint32_t max_write, time_gran;
	uint16_t max_pages, map_alignment;
	uint32_t unused[8];
};
struct forget_one { uint64_t nodeid, nlookup; };
struct getattr_in { uint32_t flags, dummy; uint64_t fh; };
struct setattr_in {
	uint32_t valid, padding;
	uint64_t fh, size, lock_owner, atime, mtime, ctime;
	uint32_t atimensec, mtimensec, ctimensec, mode, unused4, uid, gid, unused5;
};
struct mknod_in { uint32_t mode, rdev, umask, padding; };
struct mkdir_in { uint32_t mode, umask; };
struct rename2_in { uint64_t newdir; uint32_t flags, padding; };
struct create_in { uint32_t flags, mode, umask, open_flags; };
struct open_in { uint32_t flags, open_flags; };
struct release_in { uint64_t fh; uint32_t flags, release_flags; uint64_t lock_owner; };
struct read_in { uint64_t fh, offset; uint32_t size, read_flags; uint64_t lock_owner; uint32_t flags, padding; };
struct write_in { uint64_t fh, offset; uint32_t size, write_flags; uint64_t lock_owner; uint32_t flags, padding; };
struct write_out { uint32_t size, padding; };
struct fsync_in { uint64_t fh; uint32_t flags, padding; };
struct xattr_in { uint32_t size, flags; };
struct access_in { uint32_t mask, padding; };
struct fallocate_in { uint64_t fh, offset, length; uint32_t mode, padding; };
struct lseek_in { uint64_t fh, offset; uint32_t whence, padding; };

_Static_assert(sizeof(struct in_header) == 40 && sizeof(struct attr) == 88 && sizeof(struct entry_out) == 128 &&
	sizeof(struct init_out) == 64 && sizeof(struct setattr_in) == 88 && sizeof(struct write_in) == 40 &&
	sizeof(struct statfs_out) == 80, "layout of the FUSE protocol");

/* --- what differs between hosts --- */

#ifdef __APPLE__
#define DIR_ONLY O_SEARCH
#define ATIME(st) ((st)->st_atimespec)
#define MTIME(st) ((st)->st_mtimespec)
#define CTIME(st) ((st)->st_ctimespec)
#else
#define DIR_ONLY (O_PATH | O_DIRECTORY)
#define ATIME(st) ((st)->st_atim)
#define MTIME(st) ((st)->st_mtim)
#define CTIME(st) ((st)->st_ctim)
#define ENOATTR ENODATA
#endif

static int
linux_errno(int e)
{
#ifdef __APPLE__
	switch (e) {
	case EDEADLK: return (35);
	case EAGAIN: return (11);
	case ENAMETOOLONG: return (36);
	case ENOLCK: return (37);
	case ENOSYS: return (38);
	case ENOTEMPTY: return (39);
	case ELOOP: return (40);
	case ENOATTR: case ENODATA: return (61);
	case EPROTO: return (71);
	case EOVERFLOW: return (75);
	case EILSEQ: return (84);
	case ENOTSUP: case EOPNOTSUPP: return (95);
	case ETIMEDOUT: return (110);
	case ESTALE: return (116);
	case EDQUOT: return (122);
	}
	if (e > ERANGE)
		return (EIO);
#endif
	return (e);
}

/* Opens a folder by its path below another, without following links. */
static int
open_below(int top, const char *path)
{
#ifdef __APPLE__
	return (openat(top, path, DIR_ONLY | O_NOFOLLOW_ANY | O_CLOEXEC));
#else
	struct open_how how = { .flags = DIR_ONLY | O_CLOEXEC, .resolve = RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS };
	char part[NAME_MAX + 1];
	int fd, next, e;

	if ((fd = (int)syscall(SYS_openat2, top, path, &how, sizeof(how))) >= 0 || (errno != ENOSYS && errno != EPERM))
		return (fd);
	for (fd = top;; fd = next) {
		size_t n = strcspn(path, "/");

		snprintf(part, sizeof(part), "%.*s", (int)n, path);
		next = n > NAME_MAX ? (errno = ENAMETOOLONG, -1) : openat(fd, part, DIR_ONLY | O_NOFOLLOW | O_CLOEXEC);
		e = errno;
		if (fd != top)
			close(fd);
		errno = e;
		if (next < 0 || path[n] == '\0')
			return (next);
		path += n + 1;
	}
#endif
}

static int
rename_at(int from, const char *name, int to, const char *newname, uint32_t flags)
{
	if (flags == 0)
		return (renameat(from, name, to, newname));
	if (flags != GUEST_RENAME_NOREPLACE && flags != GUEST_RENAME_EXCHANGE) {
		errno = EINVAL;
		return (-1);
	}
#ifdef __APPLE__
	return (renameatx_np(from, name, to, newname, flags == GUEST_RENAME_EXCHANGE ? RENAME_SWAP : RENAME_EXCL));
#else
	return ((int)syscall(SYS_renameat2, from, name, to, newname, flags));
#endif
}

/* Attributes of our own on Linux live in "user.", and only those are the guest's. */
static bool
xattr_allowed(const char *name)
{
#ifdef __APPLE__
	return (true);
#else
	return (strncmp(name, "user.", 5) == 0);
#endif
}

static ssize_t
xattr_get(int fd, const char *name, void *value, size_t size)
{
#ifdef __APPLE__
	return (fgetxattr(fd, name, value, size, 0, 0));
#else
	return (fgetxattr(fd, name, value, size));
#endif
}

static int
xattr_set(int fd, const char *name, const void *value, size_t size, uint32_t flags)
{
	int f = (flags & 1 ? XATTR_CREATE : 0) | (flags & 2 ? XATTR_REPLACE : 0);

#ifdef __APPLE__
	return (fsetxattr(fd, name, value, size, 0, f));
#else
	return (fsetxattr(fd, name, value, size, f));
#endif
}

static ssize_t
xattr_list(int fd, char *names, size_t size)
{
#ifdef __APPLE__
	return (flistxattr(fd, names, size, 0));
#else
	return (flistxattr(fd, names, size));
#endif
}

static int
xattr_remove(int fd, const char *name)
{
#ifdef __APPLE__
	return (fremovexattr(fd, name, 0));
#else
	return (fremovexattr(fd, name));
#endif
}

/* --- files the guest knows, and those it has open --- */

#define BUCKETS 16384
#define MOST_PLACES 16
#define MOST_HANDLES 65536
#define MOST_KEPT 256
#define FILES_TO_SPARE 1024
/* A name of 255 UTF-16 units on APFS. */
#define NAME_SIZE 1024
/* After a change on the host, for as many ms as our agent needs to make the guest look */
#define STILL_ASKS 5000

struct node;

struct place {
	LIST_ENTRY(place) next;	/* in by_place */
	struct node *node, *dir;
	bool forget;		/* to be looked up again, for our agent (docs/spec/agent-protocol.md) */
	char name[];
};

struct node {
	LIST_ENTRY(node) by_id, by_file;
	uint64_t id;
	dev_t dev;
	ino_t ino;
	mode_t type;
	int forget;		/* said to be gone as long as so many of its names are to be looked up again */
	bool found;		/* in by_file: the inode number still means this file */
	uint64_t lookups;	/* the guest's references */
	unsigned refs;		/* ours; all of the guest's count as one */
	struct place **places;	/* where it was last seen, the newest first; more than one only with hard links */
	int nplaces;
	TAILQ_HEAD(, handle) handles;
	TAILQ_ENTRY(node) by_age;
	int kept;		/* the file as the guest last had it open, in by_age; -1 for none */
	uint64_t held_until;	/* the guest may use the size and times that it has without asking; in ms */
	uint64_t ask_until;	/* no such answer before then */
	bool left, long_ago;	/* its name has been looked up again; and that before the last fuse_server_let_go() */
};

struct handle {
	TAILQ_ENTRY(handle) next;
	uint64_t fh;		/* its slot, and above that how often the slot was used */
	int fd;
	int refs;
	bool dir;
	struct node *node;
	pthread_mutex_t lock;	/* what follows, a folder's contents as they were when the guest began to read it */
	char *entries;
	size_t *at;
	size_t count;
};

struct dir_entry {
	uint64_t ino;
	uint32_t type, namelen;
	char name[];
};

LIST_HEAD(bucket, node);
LIST_HEAD(place_bucket, place);

struct fuse_server {
	struct fuse_options opt;
	int top;
	struct stat top_stat;
	uid_t owner;		/* the host user whose files are the guest's */
	gid_t owner_group;
	bool adopt;		/* new files must be given to that user */
	mode_t umask;
	bool auto_inval;
	bool to_settle;		/* with the next statfs */
	unsigned most_handles;

	/* Held while a path is used; for writing when the guest itself moves something, so that no path changes under a request. */
	pthread_rwlock_t paths;

	pthread_mutex_t lock;	/* all that follows, and the nodes */
	struct node *root;
	struct bucket *by_id, *by_file;
	struct place_bucket *by_place;
	uint64_t next_id;
	unsigned nnodes, nhandles, nkept;
	TAILQ_HEAD(, node) by_age;
	struct handle **handles;
	uint32_t *handle_use;
	unsigned handle_slots, handle_hint;
};

struct request {
	struct fuse_server *fs;
	struct fuse_scratch *scratch;
	const struct in_header *h;
	const uint8_t *arg;	/* what follows the header, as far as it fits the scratch */
	size_t arg_len;
	size_t len;		/* of the whole request */
	struct iovec *in, *out;	/* all of it; out without the header */
	int nin, nout;
	size_t room;		/* in out */
	size_t reply;		/* bytes of the reply, in scratch->out unless... */
	bool direct;		/* ...they are in out already */
	struct node *node;
};

static struct bucket *
id_bucket(struct fuse_server *fs, uint64_t id)
{
	return (&fs->by_id[id % BUCKETS]);
}

static struct bucket *
file_bucket(struct fuse_server *fs, dev_t dev, ino_t ino)
{
	return (&fs->by_file[((uint64_t)ino * 0x9e3779b97f4a7c15ull ^ (uint64_t)dev) % BUCKETS]);
}

static struct place_bucket *
place_bucket(struct fuse_server *fs, const struct node *dir, const char *name)
{
	uint64_t h = dir->id;

	for (; *name != '\0'; name++)
		h = (h ^ (uint8_t)tolower((uint8_t)*name)) * 0x100000001b3ull;
	return (&fs->by_place[h % BUCKETS]);
}

static struct node *
node_new(struct fuse_server *fs, const struct stat *st)
{
	struct node *n = calloc(1, sizeof(*n));

	if (n == NULL)
		return (NULL);
	n->id = fs->next_id++;
	n->dev = st->st_dev;
	n->ino = st->st_ino;
	n->type = st->st_mode & S_IFMT;
	n->found = true;
	TAILQ_INIT(&n->handles);
	n->kept = -1;
	LIST_INSERT_HEAD(id_bucket(fs, n->id), n, by_id);
	LIST_INSERT_HEAD(file_bucket(fs, n->dev, n->ino), n, by_file);
	fs->nnodes++;
	return (n);
}

/* The inode number may get a new file. */
static void
node_lose(struct node *n)
{
	if (n->found) {
		LIST_REMOVE(n, by_file);
		n->found = false;
	}
}

static void
keep_no_more(struct fuse_server *fs, struct node *n)
{
	if (n->kept < 0)
		return;
	TAILQ_REMOVE(&fs->by_age, n, by_age);
	fs->nkept--;
	close(n->kept);
	n->kept = -1;
}

/*
 * macOS opens a file that it knows by a name without looking the name up, and fails if the host has just put another file there.
 * With the old one still at hand it gets that until it learns of the change.
 */
static bool
keep(struct fuse_server *fs, struct node *n, int fd)
{
	if (fs->auto_inval || n->type != S_IFREG || !n->found || n->kept >= 0 || (fcntl(fd, F_GETFL) & O_ACCMODE) == O_WRONLY)
		return (false);
	n->kept = fd;
	TAILQ_INSERT_TAIL(&fs->by_age, n, by_age);
	if (++fs->nkept > MOST_KEPT)
		keep_no_more(fs, TAILQ_FIRST(&fs->by_age));
	return (true);
}

static void node_unref(struct fuse_server *fs, struct node *n);

static void
place_drop(struct fuse_server *fs, struct node *n, int i)
{
	struct place *p = n->places[i];

	LIST_REMOVE(p, next);
	n->forget -= p->forget;
	memmove(&n->places[i], &n->places[i + 1], (size_t)(--n->nplaces - i) * sizeof(p));
	node_unref(fs, p->dir);
	free(p);
}

static void
node_unref(struct fuse_server *fs, struct node *n)
{
	if (--n->refs > 0)
		return;
	node_lose(n);
	keep_no_more(fs, n);
	LIST_REMOVE(n, by_id);
	fs->nnodes--;
	while (n->nplaces > 0)
		place_drop(fs, n, n->nplaces - 1);
	free(n->places);
	free(n);
}

static struct node *
node_get(struct fuse_server *fs, uint64_t id)
{
	struct node *n;

	pthread_mutex_lock(&fs->lock);
	LIST_FOREACH(n, id_bucket(fs, id), by_id)
		if (n->id == id) {
			n->refs++;
			break;
		}
	pthread_mutex_unlock(&fs->lock);
	return (n);
}

static void
node_put(struct fuse_server *fs, struct node *n)
{
	pthread_mutex_lock(&fs->lock);
	node_unref(fs, n);
	pthread_mutex_unlock(&fs->lock);
}

static struct node *
node_find(struct fuse_server *fs, const struct stat *st)
{
	struct node *n;

	LIST_FOREACH(n, file_bucket(fs, st->st_dev, st->st_ino), by_file)
		if (n->ino == st->st_ino && n->dev == st->st_dev)
			break;
	if (n != NULL && n->type != (st->st_mode & S_IFMT)) {
		node_lose(n);
		n = NULL;
	}
	return (n);
}

/* The file was seen as name in dir. False without memory. */
static bool
node_seen(struct fuse_server *fs, struct node *n, struct node *dir, const char *name, bool links)
{
	struct place *p, **more;
	size_t size = strlen(name) + 1;
	int i;

	if (n == fs->root)
		return (true);
	for (i = 0; i < n->nplaces; i++)
		if (n->places[i]->dir == dir && strcmp(n->places[i]->name, name) == 0) {
			p = n->places[i];
			memmove(&n->places[1], &n->places[0], (size_t)i * sizeof(p));
			n->places[0] = p;
			return (true);
		}
	/* The host may move folders while we look, but none may end up inside itself here. */
	for (struct node *up = dir; up != fs->root; up = up->places[0]->dir)
		if (up == n)
			return (true);
	if ((more = realloc(n->places, (size_t)(n->nplaces + 1) * sizeof(p))) == NULL)
		return (false);
	n->places = more;
	if ((p = malloc(sizeof(*p) + size)) == NULL)
		return (false);
	p->node = n;
	p->dir = dir;
	p->forget = false;
	memcpy(p->name, name, size);
	LIST_INSERT_HEAD(place_bucket(fs, dir, name), p, next);
	dir->refs++;
	memmove(&n->places[1], &n->places[0], (size_t)n->nplaces++ * sizeof(p));
	n->places[0] = p;
	/* Without links a file has one name, but a Mac's disk finds it by that in any case. */
	for (i = n->nplaces - 1; i > 0; i--)
		if (i >= MOST_PLACES || (!links && (n->places[i]->dir != dir || strcasecmp(n->places[i]->name, name) != 0)))
			place_drop(fs, n, i);
	return (true);
}

/* The path of a folder, or of something in it, from the top; "." for the top itself. */
static int
dir_path(struct fuse_server *fs, const struct node *dir, const char *in_it, char *buf, size_t size, const char **path)
{
	const char *name = in_it;
	char *p = buf + size;

	*--p = '\0';
	for (; name != NULL || dir != fs->root; name = NULL) {
		if (name == NULL) {
			name = dir->places[0]->name;
			dir = dir->places[0]->dir;
		}
		size_t n = strlen(name);

		if (n + 1 > (size_t)(p - buf))
			return (ENAMETOOLONG);
		if (*p != '\0')
			*--p = '/';
		p -= n;
		memcpy(p, name, n);
	}
	*path = *p != '\0' ? p : ".";
	return (0);
}

struct at {
	int fd;			/* of the folder; close_at() closes it */
	char name[NAME_SIZE];
};

static void
close_at(struct fuse_server *fs, struct at *at)
{
	if (at->fd >= 0 && at->fd != fs->top)
		close(at->fd);
	at->fd = -1;
}

static int
open_dir(struct fuse_server *fs, struct node *dir, struct at *at)
{
	char buf[PATH_MAX + 1];
	const char *path = NULL;
	int e;

	at->fd = -1;
	if (dir->type != S_IFDIR)
		return (ENOTDIR);
	if (dir == fs->root) {
		at->fd = fs->top;
		return (0);
	}
	pthread_mutex_lock(&fs->lock);
	e = dir_path(fs, dir, NULL, buf, sizeof(buf), &path);
	pthread_mutex_unlock(&fs->lock);
	if (e != 0)
		return (e);
	at->fd = open_below(fs->top, path);
	return (at->fd >= 0 ? 0 : errno == ELOOP || errno == ENOTDIR ? ESTALE : errno);
}

/* Finds a file again. */
static int
open_place(struct fuse_server *fs, struct node *n, struct at *at, struct stat *st)
{
	struct node *dir;
	int e;

	if (n == fs->root) {
		at->fd = fs->top;
		strcpy(at->name, ".");
		return (fstat(fs->top, st) == 0 ? 0 : errno);
	}
	for (;;) {
		pthread_mutex_lock(&fs->lock);
		dir = n->places[0]->dir;
		dir->refs++;
		snprintf(at->name, sizeof(at->name), "%s", n->places[0]->name);
		pthread_mutex_unlock(&fs->lock);

		if ((e = open_dir(fs, dir, at)) == 0) {
			if (fstatat(at->fd, at->name, st, AT_SYMLINK_NOFOLLOW) != 0)
				e = errno;
			else if (st->st_dev != n->dev || st->st_ino != n->ino || (st->st_mode & S_IFMT) != n->type)
				e = ESTALE;
			if (e != 0)
				close_at(fs, at);
		}

		pthread_mutex_lock(&fs->lock);
		bool again = (e == ENOENT || e == ESTALE) && n->nplaces > 1;
		if (again && n->places[0]->dir == dir && strcmp(n->places[0]->name, at->name) == 0)
			place_drop(fs, n, 0);
		node_unref(fs, dir);
		pthread_mutex_unlock(&fs->lock);
		if (!again)
			return (e);
	}
}

/* Opens a file that a folder holds under a name, and nothing but a file or a folder. */
static int
open_name(const struct at *at, int flags, struct stat *st, int *fd)
{
	int e;

	if ((*fd = openat(at->fd, at->name, flags | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)) < 0)
		return (errno);
	e = fstat(*fd, st) != 0 ? errno : S_ISREG(st->st_mode) || S_ISDIR(st->st_mode) ? 0 : EINVAL;
	if (e != 0)
		close(*fd);
	return (e);
}

static int
open_node(struct fuse_server *fs, struct node *n, int flags, int *fd)
{
	struct stat st;
	struct at at;
	int e;

	if (n->type != S_IFREG && n->type != S_IFDIR)
		return (n->type == S_IFLNK ? ELOOP : ENOTSUP);
	if ((e = open_place(fs, n, &at, &st)) != 0)
		return (e);
	if ((e = open_name(&at, flags, &st, fd)) == 0 && (st.st_dev != n->dev || st.st_ino != n->ino)) {
		close(*fd);
		e = ESTALE;
	}
	close_at(fs, &at);
	return (e);
}

/* The guest's caches read a page before they write a part of it, also for a file opened only for writing. */
static int
open_flags(struct fuse_server *fs, uint32_t guest, int *flags)
{
	*flags = (guest & GUEST_ACCMODE) == 0 ? O_RDONLY : O_RDWR;
	return (*flags != O_RDONLY && fs->opt.readonly ? EROFS : 0);
}

static struct handle *
handle_get(struct fuse_server *fs, uint64_t fh, bool dir)
{
	uint32_t slot = (uint32_t)fh;
	struct handle *h = NULL;

	pthread_mutex_lock(&fs->lock);
	if (slot < fs->handle_slots && (h = fs->handles[slot]) != NULL) {
		if (h->fh == fh && h->dir == dir)
			h->refs++;
		else
			h = NULL;
	}
	pthread_mutex_unlock(&fs->lock);
	return (h);
}

static void
handle_unref(struct fuse_server *fs, struct handle *h)
{
	if (--h->refs > 0)
		return;
	TAILQ_REMOVE(&h->node->handles, h, next);
	if (h->dir || !keep(fs, h->node, h->fd))
		close(h->fd);
	node_unref(fs, h->node);
	fs->nhandles--;
	pthread_mutex_destroy(&h->lock);
	free(h->entries);
	free(h->at);
	free(h);
}

static void
handle_put(struct fuse_server *fs, struct handle *h)
{
	pthread_mutex_lock(&fs->lock);
	handle_unref(fs, h);
	pthread_mutex_unlock(&fs->lock);
}

static int
handle_new(struct fuse_server *fs, struct node *n, int fd, bool dir, uint64_t *fh)
{
	struct handle *h = calloc(1, sizeof(*h));
	unsigned slot;

	if (h == NULL)
		return (ENOMEM);
	pthread_mutex_lock(&fs->lock);
	if (fs->nhandles >= fs->most_handles) {
		pthread_mutex_unlock(&fs->lock);
		free(h);
		return (ENFILE);
	}
	for (slot = fs->handle_hint; slot < fs->handle_slots && fs->handles[slot] != NULL; slot++)
		;
	if (slot == fs->handle_slots) {
		unsigned more = slot == 0 ? 64 : slot * 2;
		struct handle **handles = realloc(fs->handles, more * sizeof(*handles));
		uint32_t *use = handles == NULL ? NULL : realloc(fs->handle_use, more * sizeof(*use));

		if (handles != NULL)
			fs->handles = handles;
		if (use == NULL) {
			pthread_mutex_unlock(&fs->lock);
			free(h);
			return (ENOMEM);
		}
		fs->handle_use = use;
		memset(&handles[slot], 0, (more - slot) * sizeof(*handles));
		memset(&use[slot], 0, (more - slot) * sizeof(*use));
		fs->handle_slots = more;
	}
	fs->handle_hint = slot + 1;
	h->fh = *fh = (uint64_t)++fs->handle_use[slot] << 32 | slot;
	h->fd = fd;
	h->refs = 1;
	h->dir = dir;
	h->node = n;
	pthread_mutex_init(&h->lock, NULL);
	n->refs++;
	TAILQ_INSERT_TAIL(&n->handles, h, next);
	fs->handles[slot] = h;
	fs->nhandles++;
	pthread_mutex_unlock(&fs->lock);
	return (0);
}

static void
handle_release(struct fuse_server *fs, uint64_t fh, bool dir)
{
	uint32_t slot = (uint32_t)fh;
	struct handle *h;

	pthread_mutex_lock(&fs->lock);
	if (slot < fs->handle_slots && (h = fs->handles[slot]) != NULL && h->fh == fh && h->dir == dir) {
		fs->handles[slot] = NULL;
		if (slot < fs->handle_hint)
			fs->handle_hint = slot;
		handle_unref(fs, h);
	}
	pthread_mutex_unlock(&fs->lock);
}

static int
node_stat(struct fuse_server *fs, struct node *n, struct stat *st)
{
	struct handle *h;
	struct at at;
	int e;

	if ((e = open_place(fs, n, &at, st)) == 0) {
		close_at(fs, &at);
		return (0);
	}
	/* A file that is open may have no name any more. */
	pthread_mutex_lock(&fs->lock);
	if ((h = TAILQ_FIRST(&n->handles)) != NULL)
		e = fstat(h->fd, st) == 0 ? 0 : errno;
	else if (n->kept >= 0)
		e = fstat(n->kept, st) == 0 ? 0 : errno;
	pthread_mutex_unlock(&fs->lock);
	return (e);
}

static void
node_forget(struct fuse_server *fs, uint64_t id, uint64_t count)
{
	struct node *n;

	pthread_mutex_lock(&fs->lock);
	LIST_FOREACH(n, id_bucket(fs, id), by_id)
		if (n->id == id)
			break;
	if (n != NULL && n->lookups > 0) {
		n->lookups -= MIN(count, n->lookups);
		if (n->lookups == 0)
			node_unref(fs, n);
	}
	pthread_mutex_unlock(&fs->lock);
}

/* --- replies --- */

static void
fill_attr(struct fuse_server *fs, const struct stat *st, struct attr *a)
{
	bool ours = st->st_uid == fs->owner;

	memset(a, 0, sizeof(*a));
	a->ino = st->st_ino;
	if (st->st_dev != fs->top_stat.st_dev)
		a->ino ^= (uint64_t)(st->st_dev ^ fs->top_stat.st_dev) << 40;
	a->size = (uint64_t)st->st_size;
	a->blocks = (uint64_t)st->st_blocks;
	a->atime = (uint64_t)ATIME(st).tv_sec;
	a->mtime = (uint64_t)MTIME(st).tv_sec;
	a->ctime = (uint64_t)CTIME(st).tv_sec;
	a->atimensec = (uint32_t)ATIME(st).tv_nsec;
	a->mtimensec = (uint32_t)MTIME(st).tv_nsec;
	a->ctimensec = (uint32_t)CTIME(st).tv_nsec;
	/* The owner isn't who it was on the host, so nothing may run as the owner. */
	a->mode = st->st_mode & (S_ISREG(st->st_mode) ? ~(uint32_t)(S_ISUID | S_ISGID) : ~0u);
	a->nlink = (uint32_t)st->st_nlink;
	a->uid = ours ? fs->opt.uid : st->st_uid;
	a->gid = ours ? fs->opt.gid : st->st_gid;
	a->rdev = (uint32_t)st->st_rdev;
	a->blksize = (uint32_t)st->st_blksize;
}

static uint64_t
now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return ((uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000);
}

/*
 * How long the guest may use a file's size and times. macOS asks for them some 35 times while it copies one file. It has them
 * separately for each name that it came to the file by, so a second name could show what was true before a write by the first.
 */
static unsigned
holds(struct fuse_server *fs, struct node *n, const struct stat *st)
{
	unsigned ms = fs->opt.cache_ms;

	if (fs->auto_inval || fs->opt.hold_ms <= ms)
		return (ms);
	pthread_mutex_lock(&fs->lock);
	uint64_t now = now_ms();

	if (S_ISREG(st->st_mode) && st->st_nlink == 1 && n->lookups <= 1 && n->forget == 0 && now >= n->ask_until) {
		ms = fs->opt.hold_ms;
		n->held_until = now + ms;
	}
	pthread_mutex_unlock(&fs->lock);
	return (ms);
}

static void
fill_entry(struct fuse_server *fs, struct node *n, const struct stat *st, struct entry_out *e)
{
	unsigned ms = holds(fs, n, st);

	e->generation = 0;
	e->entry_valid = fs->opt.cache_ms / 1000;
	e->entry_nsec = fs->opt.cache_ms % 1000 * 1000000;
	e->attr_valid = ms / 1000;
	e->attr_nsec = ms % 1000 * 1000000;
	fill_attr(fs, st, &e->attr);
}

/* The guest gets to know a file. */
static int
enter(struct fuse_server *fs, struct node *dir, const char *name, const struct stat *st, struct entry_out *e, struct node **got)
{
	struct node *n;

	pthread_mutex_lock(&fs->lock);
	if ((n = node_find(fs, st)) == NULL) {
		if ((n = node_new(fs, st)) == NULL) {
			pthread_mutex_unlock(&fs->lock);
			return (ENOMEM);
		}
	}
	n->refs++;
	if (!node_seen(fs, n, dir, name, st->st_nlink > 1 && !S_ISDIR(st->st_mode))) {
		node_unref(fs, n);
		pthread_mutex_unlock(&fs->lock);
		return (ENOMEM);
	}
	if (n->lookups++ == 0)
		n->refs++;
	e->nodeid = n->id;
	pthread_mutex_unlock(&fs->lock);
	fill_entry(fs, n, st, e);
	if (got != NULL)
		*got = n;
	else
		node_put(fs, n);
	return (0);
}

/* A reply of this size at the start of scratch->out */
static void *
reply(struct request *r, size_t size)
{
	memset(r->scratch->out, 0, size);
	r->reply = size;
	return (r->scratch->out);
}

static int
reply_attr(struct request *r, const struct stat *st)
{
	struct attr_out *o = reply(r, sizeof(*o));

	unsigned ms = holds(r->fs, r->node, st);

	o->valid = ms / 1000;
	o->nsec = ms % 1000 * 1000000;
	fill_attr(r->fs, st, &o->attr);
	return (0);
}

/* The next string of the request, which moves on behind it; NULL if there is none. */
static const char *
next_string(struct request *r)
{
	const char *s = (const char *)r->arg;
	const uint8_t *end = memchr(r->arg, '\0', r->arg_len);

	if (end == NULL)
		return (NULL);
	r->arg_len -= (size_t)(end + 1 - r->arg);
	r->arg = end + 1;
	return (s);
}

/* The next string as the name of something in a folder */
static int
next_name(struct request *r, char *name)
{
	const char *s = next_string(r);

	if (s == NULL || *s == '\0' || strchr(s, '/') != NULL)
		return (EINVAL);
	if (strcmp(s, ".") == 0 || strcmp(s, "..") == 0)
		return (EINVAL);
	return ((size_t)snprintf(name, NAME_SIZE, "%s", s) < NAME_SIZE ? 0 : ENAMETOOLONG);
}

#define ARG(r, type) ((r)->arg_len < sizeof(type) ? NULL : (const type *)(const void *)(r)->arg)

static void
skip_arg(struct request *r, size_t size)
{
	r->arg += size;
	r->arg_len -= size;
}

static int
writable(struct request *r)
{
	return (r->fs->opt.readonly ? EROFS : 0);
}

/* --- requests --- */

static int
do_init(struct request *r)
{
	const struct init_in *in = ARG(r, struct init_in);
	struct fuse_server *fs = r->fs;
	struct init_out *o;

	if (in == NULL)
		return (EINVAL);
	if (in->major < FUSE_MAJOR || (in->major == FUSE_MAJOR && in->minor < FUSE_LEAST_MINOR))
		return (EPROTO);
	if (fs->opt.trace)
		fprintf(stderr, "uvm-vmm: fs init: the guest speaks %u.%u, flags %#x, readahead %u\r\n", in->major, in->minor, in->flags, in->max_readahead);
	o = reply(r, sizeof(*o));
	o->major = FUSE_MAJOR;
	o->minor = FUSE_MINOR;
	/* It asks again with ours. */
	if (in->major > FUSE_MAJOR)
		return (0);
	o->minor = MIN(in->minor, FUSE_MINOR);
	o->max_readahead = in->max_readahead;
	o->flags = in->flags & INIT_FLAGS;
	o->max_background = 64;
	o->congestion_threshold = 48;
	o->max_write = MAX_WRITE;
	o->time_gran = 1;
	o->max_pages = MAX_WRITE / 4096;
	fs->auto_inval = (o->flags & INIT_AUTO_INVAL_DATA) != 0;
	if (!fs->auto_inval && fs->opt.never_looks != NULL)
		fs->opt.never_looks(fs->opt.arg, (uint64_t)fs->top_stat.st_ino);
	if (o->minor < 23)
		r->reply = 24;
	return (0);
}

static int
lookup(struct request *r, const struct at *at, struct entry_out *e, struct node **got)
{
	struct stat st;

	if (fstatat(at->fd, at->name, &st, AT_SYMLINK_NOFOLLOW) != 0)
		return (errno);
	return (enter(r->fs, r->node, at->name, &st, e, got));
}

/* macOS asks for a folder by "." as well. */
static int
lookup_dots(struct request *r, bool up)
{
	struct fuse_server *fs = r->fs;
	struct node *n = r->node;
	struct stat st;
	int e;

	if (n->type != S_IFDIR)
		return (ENOTDIR);
	pthread_mutex_lock(&fs->lock);
	if (up && n != fs->root)
		n = n->places[0]->dir;
	n->refs++;
	pthread_mutex_unlock(&fs->lock);
	if ((e = node_stat(fs, n, &st)) == 0) {
		struct entry_out *o = reply(r, sizeof(*o));

		pthread_mutex_lock(&fs->lock);
		if (n->lookups++ == 0)
			n->refs++;
		pthread_mutex_unlock(&fs->lock);
		o->nodeid = n->id;
		fill_entry(fs, n, &st, o);
	}
	node_put(fs, n);
	return (e);
}

/* The guest looks a name up again. Says whether it has read the file that the name led to. */
static bool
forgotten(struct fuse_server *fs, struct node *dir, const char *name)
{
	struct place *p;
	bool reads = false;

	pthread_mutex_lock(&fs->lock);
	LIST_FOREACH(p, place_bucket(fs, dir, name), next)
		if (p->dir == dir && strcmp(p->name, name) == 0) {
			reads |= p->forget && p->node->kept >= 0;
			p->node->forget -= p->forget;
			p->forget = false;
			p->node->left = true;
		}
	pthread_mutex_unlock(&fs->lock);
	return (reads);
}

static int
do_lookup(struct request *r)
{
	const char *name = (const char *)r->arg;
	struct node *n;
	struct at at;
	bool reads;
	int e, fd;

	if (r->node == r->fs->root && r->fs->opt.settle != NULL && !r->fs->auto_inval && r->arg_len > sizeof(FUSE_SETTLE_NAME) &&
	    memcmp(name, FUSE_SETTLE_NAME, sizeof(FUSE_SETTLE_NAME) - 1) == 0) {
		__atomic_store_n(&r->fs->to_settle, true, __ATOMIC_SEQ_CST);
		return (ENOENT);
	}
	if ((r->arg_len == 2 && strcmp(name, ".") == 0) || (r->arg_len == 3 && strcmp(name, "..") == 0))
		return (lookup_dots(r, name[1] == '.'));
	if ((e = next_name(r, at.name)) != 0 || (e = open_dir(r->fs, r->node, &at)) != 0)
		return (e);
	reads = forgotten(r->fs, r->node, at.name);
	e = lookup(r, &at, reply(r, sizeof(struct entry_out)), reads ? &n : NULL);
	close_at(r->fs, &at);
	if (reads && e == 0) {
		/* The host may replace this one, too, before the guest gets to open it. */
		bool open = open_node(r->fs, n, O_RDONLY, &fd) == 0;

		pthread_mutex_lock(&r->fs->lock);
		if (open && !keep(r->fs, n, fd))
			close(fd);
		node_unref(r->fs, n);
		pthread_mutex_unlock(&r->fs->lock);
	}
	return (e);
}

static int
do_getattr(struct request *r)
{
	const struct getattr_in *in = ARG(r, struct getattr_in);
	struct handle *h = NULL;
	struct stat st;
	int e;

	if (in != NULL && (in->flags & GETATTR_FH) && (h = handle_get(r->fs, in->fh, r->node->type == S_IFDIR)) != NULL) {
		e = fstat(h->fd, &st) == 0 ? 0 : errno;
		handle_put(r->fs, h);
	} else
		e = node_stat(r->fs, r->node, &st);
	if (!r->fs->auto_inval && (e == ESTALE || r->node->forget > 0))
		e = ENOENT;
	return (e != 0 ? e : reply_attr(r, &st));
}

static int
set_size(struct request *r, struct handle *h, uint64_t size)
{
	int fd, e;

	if (r->node->type != S_IFREG)
		return (r->node->type == S_IFDIR ? EISDIR : EINVAL);
	if (size > INT64_MAX)
		return (EFBIG);
	if (h != NULL && ftruncate(h->fd, (off_t)size) == 0)
		return (0);
	if ((e = open_node(r->fs, r->node, O_WRONLY, &fd)) != 0)
		return (e);
	e = ftruncate(fd, (off_t)size) == 0 ? 0 : errno;
	close(fd);
	return (e);
}

static struct timespec
time_to_set(uint32_t valid, uint32_t set, uint32_t now, uint64_t sec, uint32_t nsec)
{
	struct timespec ts = { .tv_nsec = UTIME_OMIT };

	if (valid & now)
		ts.tv_nsec = UTIME_NOW;
	else if (valid & set)
		ts = (struct timespec) { .tv_sec = (time_t)sec, .tv_nsec = (long)MIN(nsec, 999999999u) };
	return (ts);
}

static int
do_setattr(struct request *r)
{
	const struct setattr_in *in = ARG(r, struct setattr_in);
	struct fuse_server *fs = r->fs;
	struct handle *h = NULL;
	struct stat st;
	struct at at = { .fd = -1 };
	int e;

	if (in == NULL)
		return (EINVAL);
	if ((e = writable(r)) != 0)
		return (e);
	if (in->valid & SET_FH)
		h = handle_get(fs, in->fh, r->node->type == S_IFDIR);
	if ((in->valid & SET_SIZE) && (e = set_size(r, h, in->size)) != 0)
		goto out;
	/* macOS sets it for each write() and mmap(), which would change the host's ctime as well. */
	bool only_read = !fs->auto_inval && (in->valid & ~SET_FH) == SET_ATIME;
	if (!only_read && in->valid & (SET_MODE | SET_ATIME | SET_MTIME | SET_ATIME_NOW | SET_MTIME_NOW)) {
		struct timespec ts[2] = {
			time_to_set(in->valid, SET_ATIME, SET_ATIME_NOW, in->atime, in->atimensec),
			time_to_set(in->valid, SET_MTIME, SET_MTIME_NOW, in->mtime, in->mtimensec),
		};
		mode_t mode = in->mode & (r->node->type == S_IFDIR ? 01777 : 0777);
		bool times = ts[0].tv_nsec != UTIME_OMIT || ts[1].tv_nsec != UTIME_OMIT;

		if ((e = open_place(fs, r->node, &at, &st)) != 0 && h == NULL)
			goto out;
		if (e != 0)
			e = ((in->valid & SET_MODE) && fchmod(h->fd, mode) != 0) || (times && futimens(h->fd, ts) != 0) ? errno : 0;
		else if ((in->valid & SET_MODE) && fchmodat(at.fd, at.name, mode, AT_SYMLINK_NOFOLLOW) != 0)
			e = errno;
		else if (times && utimensat(at.fd, at.name, ts, AT_SYMLINK_NOFOLLOW) != 0)
			e = errno;
		if (e != 0)
			goto out;
	}
	e = h != NULL ? (fstat(h->fd, &st) == 0 ? 0 : errno) : node_stat(fs, r->node, &st);
	if (e == 0)
		e = reply_attr(r, &st);
out:
	close_at(fs, &at);
	if (h != NULL)
		handle_put(fs, h);
	return (e);
}

static int
do_readlink(struct request *r)
{
	struct stat st;
	struct at at;
	ssize_t n;
	int e;

	if (r->node->type != S_IFLNK)
		return (EINVAL);
	if ((e = open_place(r->fs, r->node, &at, &st)) != 0)
		return (e);
	n = readlinkat(at.fd, at.name, (char *)r->scratch->out, sizeof(r->scratch->out));
	e = n < 0 ? errno : 0;
	close_at(r->fs, &at);
	r->reply = n < 0 ? 0 : (size_t)n;
	return (e);
}

/* What the guest just made under at gets its mode, which the process's umask cut down, and its owner. */
static int
finish_new(struct fuse_server *fs, const struct at *at, mode_t mode, bool link)
{
	if (!link && (mode & fs->umask) != 0 && fchmodat(at->fd, at->name, mode, AT_SYMLINK_NOFOLLOW) != 0)
		return (errno);
	if (fs->adopt && fchownat(at->fd, at->name, fs->owner, fs->owner_group, AT_SYMLINK_NOFOLLOW) != 0)
		return (errno);
	return (0);
}

static int
make(struct request *r, struct at *at, mode_t mode, const char *target)
{
	struct fuse_server *fs = r->fs;
	mode_t bits = mode & 0777;
	int fd, e;

	if ((e = open_dir(fs, r->node, at)) != 0)
		return (e);
	switch (mode & S_IFMT) {
	case S_IFDIR:
		bits = mode & 01777;
		e = mkdirat(at->fd, at->name, bits) == 0 ? 0 : errno;
		break;
	case S_IFLNK:
		e = symlinkat(target, at->fd, at->name) == 0 ? 0 : errno;
		break;
	case S_IFIFO:
		e = mkfifoat(at->fd, at->name, bits) == 0 ? 0 : errno;
		break;
	case S_IFREG:
	case 0:
		fd = openat(at->fd, at->name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, bits);
		e = fd >= 0 ? 0 : errno;
		if (fd >= 0)
			close(fd);
		break;
	default:
		e = EPERM;
	}
	if (e == 0)
		e = finish_new(fs, at, bits, target != NULL);
	if (e == 0)
		e = lookup(r, at, reply(r, sizeof(struct entry_out)), NULL);
	close_at(fs, at);
	return (e);
}

static int
do_make(struct request *r)
{
	const struct mknod_in *nod = ARG(r, struct mknod_in);
	const struct mkdir_in *dir = ARG(r, struct mkdir_in);
	const char *target;
	struct at at;
	mode_t mode;
	int e;

	if ((e = writable(r)) != 0)
		return (e);
	switch (r->h->opcode) {
	case FUSE_MKNOD:
		if (nod == NULL)
			return (EINVAL);
		mode = (mode_t)nod->mode;
		skip_arg(r, sizeof(*nod));
		e = next_name(r, at.name);
		return (e != 0 ? e : (mode & S_IFMT) == S_IFDIR || (mode & S_IFMT) == S_IFLNK ? EPERM : make(r, &at, mode, NULL));
	case FUSE_MKDIR:
		if (dir == NULL)
			return (EINVAL);
		mode = (mode_t)((dir->mode & 07777) | S_IFDIR);
		skip_arg(r, sizeof(*dir));
		e = next_name(r, at.name);
		return (e != 0 ? e : make(r, &at, mode, NULL));
	default:
		if ((e = next_name(r, at.name)) != 0)
			return (e);
		if ((target = next_string(r)) == NULL)
			return (EINVAL);
		return (make(r, &at, S_IFLNK, target));
	}
}

/* What a name stands for is about to go. */
static void
lose_name(struct fuse_server *fs, const struct stat *st)
{
	struct node *n;

	pthread_mutex_lock(&fs->lock);
	if ((S_ISDIR(st->st_mode) || st->st_nlink <= 1) && (n = node_find(fs, st)) != NULL && n != fs->root) {
		node_lose(n);
		keep_no_more(fs, n);
	}
	pthread_mutex_unlock(&fs->lock);
}

static int
do_remove(struct request *r)
{
	struct fuse_server *fs = r->fs;
	struct stat st;
	struct at at;
	int e;

	if ((e = writable(r)) != 0 || (e = next_name(r, at.name)) != 0 || (e = open_dir(fs, r->node, &at)) != 0)
		return (e);
	if (fstatat(at.fd, at.name, &st, AT_SYMLINK_NOFOLLOW) != 0 ||
	    unlinkat(at.fd, at.name, r->h->opcode == FUSE_RMDIR ? AT_REMOVEDIR : 0) != 0)
		e = errno;
	else
		lose_name(fs, &st);
	close_at(fs, &at);
	return (e);
}

static void
moved(struct fuse_server *fs, const struct at *at, struct node *dir)
{
	struct stat st;
	struct node *n;

	if (fstatat(at->fd, at->name, &st, AT_SYMLINK_NOFOLLOW) != 0)
		return;
	pthread_mutex_lock(&fs->lock);
	if ((n = node_find(fs, &st)) != NULL)
		(void)node_seen(fs, n, dir, at->name, st.st_nlink > 1 && !S_ISDIR(st.st_mode));
	pthread_mutex_unlock(&fs->lock);
}

static int
do_rename(struct request *r)
{
	const struct rename2_in *in = ARG(r, struct rename2_in);
	const uint64_t *newdir = ARG(r, uint64_t);
	struct fuse_server *fs = r->fs;
	uint32_t flags = 0;
	struct at from = { .fd = -1 }, to = { .fd = -1 };
	struct stat old;
	struct node *dir;
	bool replaces;
	int e;

	if ((e = writable(r)) != 0)
		return (e);
	if (newdir == NULL || (r->h->opcode == FUSE_RENAME2 && in == NULL))
		return (EINVAL);
	if ((dir = node_get(fs, *newdir)) == NULL)
		return (ESTALE);
	if (r->h->opcode == FUSE_RENAME2)
		flags = in->flags;
	skip_arg(r, r->h->opcode == FUSE_RENAME2 ? sizeof(*in) : sizeof(*newdir));
	if ((e = next_name(r, from.name)) == 0 && (e = next_name(r, to.name)) == 0 && (e = open_dir(fs, r->node, &from)) == 0 &&
	    (e = open_dir(fs, dir, &to)) == 0) {
		replaces = flags == 0 && fstatat(to.fd, to.name, &old, AT_SYMLINK_NOFOLLOW) == 0;
		if (rename_at(from.fd, from.name, to.fd, to.name, flags) != 0)
			e = errno;
		else {
			struct stat now;

			/* Two names of one file stay as they are. */
			if (replaces && !(fstatat(to.fd, to.name, &now, AT_SYMLINK_NOFOLLOW) == 0 && now.st_dev == old.st_dev &&
			    now.st_ino == old.st_ino))
				lose_name(fs, &old);
			moved(fs, &to, dir);
			if (flags == GUEST_RENAME_EXCHANGE)
				moved(fs, &from, r->node);
		}
	}
	close_at(fs, &from);
	close_at(fs, &to);
	node_put(fs, dir);
	return (e);
}

static int
do_link(struct request *r)
{
	const uint64_t *old = ARG(r, uint64_t);
	struct fuse_server *fs = r->fs;
	struct at from = { .fd = -1 }, to = { .fd = -1 };
	struct stat st;
	struct node *n;
	int e;

	if ((e = writable(r)) != 0)
		return (e);
	if (old == NULL)
		return (EINVAL);
	if ((n = node_get(fs, *old)) == NULL)
		return (ESTALE);
	skip_arg(r, sizeof(*old));
	if (n->type == S_IFDIR)
		e = EPERM;
	else if ((e = next_name(r, to.name)) == 0 && (e = open_place(fs, n, &from, &st)) == 0 &&
	    (e = open_dir(fs, r->node, &to)) == 0) {
		if (linkat(from.fd, from.name, to.fd, to.name, 0) != 0)
			e = errno;
		else
			e = lookup(r, &to, reply(r, sizeof(struct entry_out)), NULL);
	}
	close_at(fs, &from);
	close_at(fs, &to);
	node_put(fs, n);
	return (e);
}

static void
fill_open(struct fuse_server *fs, struct open_out *o, uint64_t fh)
{
	memset(o, 0, sizeof(*o));
	o->fh = fh;
	o->flags = fs->auto_inval ? OPEN_KEEP_CACHE : 0;
}

static int
do_open(struct request *r)
{
	const struct open_in *in = ARG(r, struct open_in);
	struct fuse_server *fs = r->fs;
	bool dir = r->h->opcode == FUSE_OPENDIR;
	uint64_t fh;
	int fd, e, flags;

	if (in == NULL)
		return (EINVAL);
	if (dir != (r->node->type == S_IFDIR))
		return (dir ? ENOTDIR : EISDIR);
	if ((e = open_flags(fs, dir ? 0 : in->flags, &flags)) != 0)
		return (e);
	e = open_node(fs, r->node, flags | (dir ? O_DIRECTORY : 0), &fd);
	if (e == EACCES && flags == O_RDWR)
		e = open_node(fs, r->node, (in->flags & GUEST_ACCMODE) == 1 ? O_WRONLY : O_RDWR, &fd);
	if ((e == ESTALE || e == ENOENT) && flags == O_RDONLY) {
		pthread_mutex_lock(&fs->lock);
		if (r->node->kept >= 0 && (fd = fcntl(r->node->kept, F_DUPFD_CLOEXEC, 0)) >= 0)
			e = 0;
		pthread_mutex_unlock(&fs->lock);
	}
	if (e != 0)
		return (e);
	if ((e = handle_new(fs, r->node, fd, dir, &fh)) != 0) {
		close(fd);
		return (e);
	}
	fill_open(fs, reply(r, sizeof(struct open_out)), fh);
	if (dir)
		((struct open_out *)(void *)r->scratch->out)->flags = 0;
	return (0);
}

static int
do_create(struct request *r)
{
	const struct create_in *in = ARG(r, struct create_in);
	struct fuse_server *fs = r->fs;
	struct { struct entry_out entry; struct open_out open; } *o;
	struct node *n = NULL;
	uint32_t guest;
	mode_t mode;
	struct stat st;
	struct at at;
	uint64_t fh;
	int fd = -1, e;

	if ((e = writable(r)) != 0)
		return (e);
	if (in == NULL)
		return (EINVAL);
	guest = in->flags;
	mode = (mode_t)in->mode & 0777;
	skip_arg(r, sizeof(*in));
	if ((e = next_name(r, at.name)) != 0 || (e = open_dir(fs, r->node, &at)) != 0)
		return (e);
	fd = openat(at.fd, at.name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode);
	if (fd >= 0) {
		if ((e = finish_new(fs, &at, mode, false)) == 0 && fstat(fd, &st) != 0)
			e = errno;
	} else if (errno != EEXIST || (guest & GUEST_EXCL))
		e = errno;
	else {
		e = open_name(&at, (guest & GUEST_ACCMODE) == 0 ? O_RDONLY : O_RDWR, &st, &fd);
		if (e == EACCES && (guest & GUEST_ACCMODE) == 1)
			e = open_name(&at, O_WRONLY, &st, &fd);
		if (e != 0)
			fd = -1;
		else if (S_ISDIR(st.st_mode))
			e = EISDIR;
	}
	if (e == 0) {
		o = reply(r, sizeof(*o));
		if ((e = enter(fs, r->node, at.name, &st, &o->entry, &n)) == 0) {
			if ((e = handle_new(fs, n, fd, false, &fh)) == 0) {
				fd = -1;
				fill_open(fs, &o->open, fh);
			} else
				node_forget(fs, n->id, 1);
			node_put(fs, n);
		}
	}
	if (fd >= 0)
		close(fd);
	close_at(fs, &at);
	return (e);
}

static int
do_release(struct request *r)
{
	const struct release_in *in = ARG(r, struct release_in);

	if (in == NULL)
		return (EINVAL);
	handle_release(r->fs, in->fh, r->h->opcode == FUSE_RELEASEDIR);
	return (0);
}

static int
do_read(struct request *r)
{
	const struct read_in *in = ARG(r, struct read_in);
	struct handle *h;
	size_t want, done = 0;
	ssize_t n = 0;

	if (in == NULL || in->offset > INT64_MAX - MAX_WRITE)
		return (EINVAL);
	if ((h = handle_get(r->fs, in->fh, false)) == NULL)
		return (EBADF);
	want = MIN(in->size, MIN(r->room, MAX_WRITE));
	vq_iov_clip(r->out, &r->nout, want);
	while (done < want) {
		n = preadv(h->fd, r->out, MIN(r->nout, IOV_MAX), (off_t)(in->offset + done));
		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		done += (size_t)n;
		vq_iov_skip(&r->out, &r->nout, (size_t)n);
	}
	handle_put(r->fs, h);
	r->reply = done;
	r->direct = true;
	return (n < 0 && done == 0 ? errno : 0);
}

static int
do_write(struct request *r)
{
	const struct write_in *in = ARG(r, struct write_in);
	struct write_out *o;
	struct handle *h;
	size_t want, done = 0;
	ssize_t n = 0;
	int e = 0;

	if (in == NULL || in->offset > INT64_MAX - MAX_WRITE)
		return (EINVAL);
	if ((e = writable(r)) != 0)
		return (e);
	want = in->size;
	if (want > MAX_WRITE || r->len - sizeof(struct in_header) - sizeof(*in) < want)
		return (EINVAL);
	if ((h = handle_get(r->fs, in->fh, false)) == NULL)
		return (EBADF);
	vq_iov_skip(&r->in, &r->nin, sizeof(struct in_header) + sizeof(*in));
	vq_iov_clip(r->in, &r->nin, want);
	while (done < want) {
		n = pwritev(h->fd, r->in, MIN(r->nin, IOV_MAX), (off_t)(in->offset + done));
		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		done += (size_t)n;
		vq_iov_skip(&r->in, &r->nin, (size_t)n);
	}
	if (n < 0 && done == 0)
		e = errno;
	handle_put(r->fs, h);
	if (e == 0) {
		o = reply(r, sizeof(*o));
		o->size = (uint32_t)done;
	}
	return (e);
}

static int
do_statfs(struct request *r)
{
	struct statvfs s;
	struct statfs_out *o;

	if (__atomic_exchange_n(&r->fs->to_settle, false, __ATOMIC_SEQ_CST))
		r->fs->opt.settle(r->fs->opt.arg);
	if (fstatvfs(r->fs->top, &s) != 0)
		return (errno);
	o = reply(r, sizeof(*o));
	o->blocks = s.f_blocks;
	o->bfree = s.f_bfree;
	o->bavail = s.f_bavail;
	o->files = s.f_files;
	o->ffree = s.f_ffree;
	o->bsize = BEST_SIZE;
	o->namelen = (uint32_t)s.f_namemax;
	o->frsize = (uint32_t)s.f_frsize;
	return (0);
}

static int
do_fsync(struct request *r)
{
	const struct fsync_in *in = ARG(r, struct fsync_in);
	struct handle *h;
	int e;

	if (in == NULL)
		return (EINVAL);
	if ((h = handle_get(r->fs, in->fh, r->h->opcode == FUSE_FSYNCDIR)) == NULL)
		return (EBADF);
	/* macOS asks for it whenever a file is closed, some 10 ms each. The host has the data, whatever becomes of the VM. */
	if (!r->fs->auto_inval) {
		handle_put(r->fs, h);
		return (0);
	}
#ifdef __linux__
	if (in->flags & FSYNC_DATA)
		e = fdatasync(h->fd);
	else
#endif
		e = fsync(h->fd);
	e = e == 0 ? 0 : errno;
	handle_put(r->fs, h);
	return (e);
}

static int
do_syncfs(struct request *r)
{
#ifdef __linux__
	int fd = openat(r->fs->top, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC), e;

	if (fd < 0)
		return (errno);
	e = syncfs(fd) == 0 ? 0 : errno;
	close(fd);
	return (e);
#else
	sync();
	return (0);
#endif
}

/* --- folders --- */

/* Reads all of it at once, so that the guest's place in it stays right while files come and go. */
static int
read_entries(struct fuse_server *fs, struct handle *h)
{
	char *entries = NULL;
	size_t *at = NULL, count = 0, slots = 0, used = 0, size = 0;
	struct dirent *d;
	int fd, e = 0;
	DIR *dir;

	if ((fd = openat(h->fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)) < 0)
		return (errno);
	if ((dir = fdopendir(fd)) == NULL) {
		e = errno;
		close(fd);
		return (e);
	}
	while (errno = 0, (d = readdir(dir)) != NULL) {
		size_t len = strlen(d->d_name), need = roundup2(sizeof(struct dir_entry) + len + 1, (size_t)8);
		struct dir_entry *n;

		if (count == slots) {
			size_t *more = realloc(at, (slots = slots == 0 ? 64 : slots * 2) * sizeof(*at));

			if (more == NULL) {
				e = ENOMEM;
				break;
			}
			at = more;
		}
		if (used + need > size) {
			char *more = realloc(entries, size = size * 2 + need + 4096);

			if (more == NULL) {
				e = ENOMEM;
				break;
			}
			entries = more;
		}
		n = (struct dir_entry *)(void *)(entries + used);
		n->ino = d->d_ino;
		/* The number of "..", which may be outside, is nobody's business. */
		if (h->node == fs->root && strcmp(d->d_name, "..") == 0)
			n->ino = fs->root->ino;
		n->type = d->d_type;
		n->namelen = (uint32_t)len;
		memcpy(n->name, d->d_name, len + 1);
		at[count++] = used;
		used += need;
	}
	if (e == 0 && d == NULL && errno != 0)
		e = errno;
	closedir(dir);
	if (e != 0) {
		free(entries);
		free(at);
		return (e);
	}
	free(h->entries);
	free(h->at);
	h->entries = entries;
	h->at = at;
	h->count = count;
	return (0);
}

static int
do_readdir(struct request *r)
{
	const struct read_in *in = ARG(r, struct read_in);
	bool plus = r->h->opcode == FUSE_READDIRPLUS;
	size_t head = plus ? sizeof(struct entry_out) : 0, most, at = 0;
	struct handle *h;
	int e = 0;

	if (in == NULL)
		return (EINVAL);
	if ((h = handle_get(r->fs, in->fh, true)) == NULL)
		return (EBADF);
	most = MIN(MIN(in->size, r->room), sizeof(r->scratch->out));
	pthread_mutex_lock(&h->lock);
	if (in->offset == 0 || h->at == NULL)
		e = read_entries(r->fs, h);
	for (uint64_t i = in->offset; e == 0 && i < h->count; i++) {
		const struct dir_entry *n = (const struct dir_entry *)(const void *)(h->entries + h->at[i]);
		size_t need = head + roundup2(sizeof(struct dirent_out) + n->namelen, (size_t)8);
		struct dirent_out *d = (struct dirent_out *)(void *)(r->scratch->out + at + head);
		bool dots = strcmp(n->name, ".") == 0 || strcmp(n->name, "..") == 0;
		struct stat st;

		if (need > most - at) {
			if (at == 0)
				e = EINVAL;
			break;
		}
		memset(r->scratch->out + at, 0, need);
		d->ino = n->ino;
		d->type = n->type;
		if (plus && !dots) {
			struct entry_out *o = (struct entry_out *)(void *)(r->scratch->out + at);

			if (fstatat(h->fd, n->name, &st, AT_SYMLINK_NOFOLLOW) != 0)
				continue;
			if ((e = enter(r->fs, h->node, n->name, &st, o, NULL)) != 0)
				break;
			d->ino = o->attr.ino;
			d->type = o->attr.mode >> 12;
		}
		d->off = i + 1;
		d->namelen = n->namelen;
		memcpy(d + 1, n->name, n->namelen);
		at += need;
	}
	pthread_mutex_unlock(&h->lock);
	handle_put(r->fs, h);
	r->reply = at;
	return (at > 0 ? 0 : e);
}

/* --- the rest --- */

static int
do_xattr(struct request *r)
{
	uint32_t op = r->h->opcode;
	const struct xattr_in *in = ARG(r, struct xattr_in);
	uint32_t size = 0, flags = 0;
	const char *name = "";
	size_t room;
	ssize_t n = 0;
	int fd, e;

	if ((op == FUSE_SETXATTR || op == FUSE_REMOVEXATTR) && (e = writable(r)) != 0)
		return (e);
	if (op != FUSE_REMOVEXATTR) {
		if (in == NULL)
			return (EINVAL);
		size = in->size;
		flags = in->flags;
		skip_arg(r, sizeof(*in));
	}
	if (op != FUSE_LISTXATTR) {
		if ((name = next_string(r)) == NULL)
			return (EINVAL);
		if (!xattr_allowed(name))
			return (op == FUSE_SETXATTR ? ENOTSUP : ENOATTR);
	}
	if (op == FUSE_SETXATTR && size > r->arg_len)
		return (size > sizeof(r->scratch->in) / 2 ? E2BIG : EINVAL);
	if (r->node->type != S_IFREG && r->node->type != S_IFDIR)
		return (op == FUSE_GETXATTR ? ENOATTR : ENOTSUP);
	if ((e = open_node(r->fs, r->node, O_RDONLY, &fd)) != 0)
		return (e);

	switch (op) {
	case FUSE_SETXATTR:
		n = xattr_set(fd, name, r->arg, size, flags);
		break;
	case FUSE_REMOVEXATTR:
		n = xattr_remove(fd, name);
		break;
	default:
		room = sizeof(r->scratch->out);
		n = op == FUSE_GETXATTR ? xattr_get(fd, name, r->scratch->out, room) : xattr_list(fd, (char *)r->scratch->out, room);
		break;
	}
	e = n < 0 ? errno : 0;
	close(fd);
	if (e != 0)
		return (e == ERANGE ? E2BIG : e);
	if (op == FUSE_SETXATTR || op == FUSE_REMOVEXATTR)
		return (0);
	if (op == FUSE_LISTXATTR) {
		char *names = (char *)r->scratch->out;
		size_t kept = 0;

		for (size_t at = 0; at < (size_t)n;) {
			size_t len = strnlen(names + at, (size_t)n - at) + 1;

			if (xattr_allowed(names + at)) {
				memmove(names + kept, names + at, len);
				kept += len;
			}
			at += len;
		}
		n = (ssize_t)kept;
	}
	if (size == 0) {
		uint32_t *o = reply(r, 8);

		*o = (uint32_t)n;
		return (0);
	}
	if ((size_t)n > size)
		return (ERANGE);
	r->reply = (size_t)n;
	return (0);
}

static int
do_access(struct request *r)
{
	const struct access_in *in = ARG(r, struct access_in);
	struct stat st;
	struct at at;
	int e;

	if (in == NULL)
		return (EINVAL);
	if ((in->mask & W_OK) && (e = writable(r)) != 0)
		return (e);
	if ((e = open_place(r->fs, r->node, &at, &st)) != 0)
		return (e);
	if (r->node->type != S_IFLNK && faccessat(at.fd, at.name, (int)in->mask & (R_OK | W_OK | X_OK), AT_EACCESS) != 0)
		e = errno;
	close_at(r->fs, &at);
	return (e);
}

static int
do_fallocate(struct request *r)
{
	const struct fallocate_in *in = ARG(r, struct fallocate_in);
	struct handle *h;
	int e;

	if (in == NULL || in->offset > INT64_MAX || in->length > INT64_MAX - in->offset)
		return (EINVAL);
	if ((e = writable(r)) != 0)
		return (e);
	if ((h = handle_get(r->fs, in->fh, false)) == NULL)
		return (EBADF);
#ifdef __linux__
	e = fallocate(h->fd, (int)in->mode, (off_t)in->offset, (off_t)in->length) == 0 ? 0 : errno;
#else
	struct stat st;

	if (in->mode != 0)
		e = ENOTSUP;
	else if (fstat(h->fd, &st) != 0 || ((uint64_t)st.st_size < in->offset + in->length &&
	    ftruncate(h->fd, (off_t)(in->offset + in->length)) != 0))
		e = errno == EINVAL ? EBADF : errno;	/* what macOS says of a file open to read */
#endif
	handle_put(r->fs, h);
	return (e);
}

static int
do_lseek(struct request *r)
{
	const struct lseek_in *in = ARG(r, struct lseek_in);
	struct handle *h;
	off_t at;

	if (in == NULL || (in->whence != GUEST_SEEK_DATA && in->whence != GUEST_SEEK_HOLE) || in->offset > INT64_MAX)
		return (EINVAL);
	if ((h = handle_get(r->fs, in->fh, false)) == NULL)
		return (EBADF);
	at = lseek(h->fd, (off_t)in->offset, in->whence == GUEST_SEEK_DATA ? SEEK_DATA : SEEK_HOLE);
	handle_put(r->fs, h);
	if (at < 0)
		return (errno);
	*(uint64_t *)reply(r, sizeof(uint64_t)) = (uint64_t)at;
	return (0);
}

static void
do_forget(struct request *r)
{
	const uint64_t *count = ARG(r, uint64_t);
	const struct forget_one *one;
	uint32_t n;

	if (count == NULL)
		return;
	if (r->h->opcode == FUSE_FORGET) {
		node_forget(r->fs, r->h->nodeid, *count);
		return;
	}
	n = *(const uint32_t *)(const void *)r->arg;
	skip_arg(r, sizeof(uint64_t));
	for (; n > 0 && (one = ARG(r, struct forget_one)) != NULL; n--) {
		node_forget(r->fs, one->nodeid, one->nlookup);
		skip_arg(r, sizeof(*one));
	}
}

static int
serve(struct request *r)
{
	switch (r->h->opcode) {
	case FUSE_LOOKUP: return (do_lookup(r));
	case FUSE_GETATTR: return (do_getattr(r));
	case FUSE_SETATTR: return (do_setattr(r));
	case FUSE_READLINK: return (do_readlink(r));
	case FUSE_SYMLINK:
	case FUSE_MKNOD:
	case FUSE_MKDIR: return (do_make(r));
	case FUSE_UNLINK:
	case FUSE_RMDIR: return (do_remove(r));
	case FUSE_RENAME:
	case FUSE_RENAME2: return (do_rename(r));
	case FUSE_LINK: return (do_link(r));
	case FUSE_OPEN:
	case FUSE_OPENDIR: return (do_open(r));
	case FUSE_READ: return (do_read(r));
	case FUSE_WRITE: return (do_write(r));
	case FUSE_STATFS: return (do_statfs(r));
	case FUSE_RELEASE:
	case FUSE_RELEASEDIR: return (do_release(r));
	case FUSE_FSYNC:
	case FUSE_FSYNCDIR: return (do_fsync(r));
	case FUSE_SETXATTR:
	case FUSE_GETXATTR:
	case FUSE_LISTXATTR:
	case FUSE_REMOVEXATTR: return (do_xattr(r));
	case FUSE_FLUSH: return (0);
	case FUSE_READDIR:
	case FUSE_READDIRPLUS: return (do_readdir(r));
	case FUSE_ACCESS: return (do_access(r));
	case FUSE_CREATE: return (do_create(r));
	case FUSE_FALLOCATE: return (do_fallocate(r));
	case FUSE_LSEEK: return (do_lseek(r));
	case FUSE_SYNCFS: return (do_syncfs(r));
	default: return (ENOSYS);
	}
}

/* Data of open files needs no path, and may take long. */
static bool
uses_paths(uint32_t opcode)
{
	switch (opcode) {
	case FUSE_READ: case FUSE_WRITE: case FUSE_FSYNC: case FUSE_FSYNCDIR: case FUSE_SYNCFS: case FUSE_FLUSH: case FUSE_LSEEK:
	case FUSE_FALLOCATE: case FUSE_STATFS: case FUSE_RELEASE: case FUSE_RELEASEDIR:
		return (false);
	default:
		return (true);
	}
}

static void
trace(const struct request *r, const uint8_t *arg, size_t len, int e)
{
	char text[80];
	size_t n = 0;

	/* Names stand behind arguments of 0 to 88 bytes, so this shows the last string. */
	while (len > 0 && arg[len - 1] == '\0')
		len--;
	for (size_t i = len; i > 0 && arg[i - 1] >= ' ' && arg[i - 1] < 127 && n < sizeof(text) - 1; i--)
		n++;
	memcpy(text, arg + len - n, n);
	text[n] = '\0';
	fprintf(stderr, "uvm-vmm: fs request %u node %llu, %zu bytes, \"%s\": error %d, %zu bytes of %zu\r\n", r->h->opcode,
		(unsigned long long)r->h->nodeid, r->len, r->h->opcode == FUSE_WRITE ? "" : text, e, r->reply, r->room);
}

size_t
fuse_server_request(struct fuse_server *fs, struct fuse_scratch *scratch, struct iovec *in, int nin, struct iovec *out, int nout)
{
	struct request r = { .fs = fs, .scratch = scratch, .in = in, .nin = nin, .out = out, .nout = nout };
	struct out_header oh = { 0 };
	struct iovec *head = out;
	size_t want, copied;
	int e;

	r.len = vq_iov_total(in, nin);
	if (r.len < sizeof(struct in_header))
		return (0);
	/* The guest may change its copy at any time. */
	copied = MIN(r.len, sizeof(scratch->in));
	vq_iov_read(in, scratch->in, MIN(copied, sizeof(struct in_header)));
	r.h = (const struct in_header *)(const void *)scratch->in;
	if (r.h->opcode == FUSE_WRITE)
		copied = MIN(copied, sizeof(struct in_header) + sizeof(struct write_in));
	vq_iov_read(in, scratch->in, copied);
	r.arg = scratch->in + sizeof(struct in_header);
	r.arg_len = copied - sizeof(struct in_header);
	r.len = MIN(r.len, r.h->len);
	if (r.len < sizeof(struct in_header))
		return (0);
	r.arg_len = MIN(r.arg_len, r.len - sizeof(struct in_header));

	if (r.h->opcode == FUSE_FORGET || r.h->opcode == FUSE_BATCH_FORGET) {
		do_forget(&r);
		return (0);
	}
	want = vq_iov_total(out, nout);
	if (r.h->opcode == FUSE_INTERRUPT || want < sizeof(oh))
		return (0);
	r.room = want - sizeof(oh);

	struct iovec rest[nout], first[nout];
	memcpy(rest, out, (size_t)nout * sizeof(*out));
	memcpy(first, out, (size_t)nout * sizeof(*out));
	head = first;
	r.out = rest;
	vq_iov_skip(&r.out, &r.nout, sizeof(oh));

	const uint8_t *arg = r.arg;
	size_t arg_len = r.arg_len;

	if (r.h->opcode == FUSE_INIT || r.h->opcode == FUSE_DESTROY) {
		fuse_server_reset(fs);
		e = r.h->opcode == FUSE_INIT ? do_init(&r) : 0;
	} else if ((r.node = node_get(fs, r.h->nodeid)) == NULL && uses_paths(r.h->opcode))
		e = ESTALE;
	else {
		bool paths = uses_paths(r.h->opcode);

		if (r.h->opcode == FUSE_RENAME || r.h->opcode == FUSE_RENAME2)
			pthread_rwlock_wrlock(&fs->paths);
		else if (paths)
			pthread_rwlock_rdlock(&fs->paths);
		e = serve(&r);
		if (paths)
			pthread_rwlock_unlock(&fs->paths);
		if (r.node != NULL)
			node_put(fs, r.node);
	}
	if (e == 0 && r.reply > r.room)
		e = EINVAL;
	if (e != 0)
		r.reply = 0;
	if (fs->opt.trace)
		trace(&r, arg, arg_len, e);

	oh.len = (uint32_t)(sizeof(oh) + r.reply);
	oh.error = -linux_errno(e);
	oh.unique = r.h->unique;
	if (r.reply > 0 && !r.direct) {
		memcpy(rest, out, (size_t)nout * sizeof(*out));
		r.out = rest;
		r.nout = nout;
		vq_iov_skip(&r.out, &r.nout, sizeof(oh));
		vq_iov_write(r.out, scratch->out, r.reply);
	}
	vq_iov_write(head, &oh, sizeof(oh));
	return (oh.len);
}

/* --- life --- */

void
fuse_server_reset(struct fuse_server *fs)
{
	pthread_rwlock_wrlock(&fs->paths);
	pthread_mutex_lock(&fs->lock);
	for (unsigned i = 0; i < fs->handle_slots; i++)
		if (fs->handles[i] != NULL) {
			struct handle *h = fs->handles[i];

			fs->handles[i] = NULL;
			handle_unref(fs, h);
		}
	fs->handle_hint = 0;
	for (unsigned i = 0; i < BUCKETS; i++) {
		struct node *n;
again:
		LIST_FOREACH(n, &fs->by_id[i], by_id)
			if (n->lookups > 0) {
				n->lookups = 0;
				node_unref(fs, n);
				goto again;
			}
	}
	pthread_mutex_unlock(&fs->lock);
	pthread_rwlock_unlock(&fs->paths);
}

/* What the guest knows by a path, NULL if nothing. With tell() also what it knows by the same in another case. */
static struct place *
known_by(struct fuse_server *fs, const char *path, void (*tell)(void *, const char *), void *arg)
{
	char buf[PATH_MAX + 1];
	const char *known;
	struct node *n = fs->root;
	struct place *p = NULL, *alike;
	char name[NAME_SIZE];

	for (size_t len; *path != '\0'; path += len + (path[len] == '/')) {
		len = strcspn(path, "/");
		if (len == 0 || len >= sizeof(name))
			return (NULL);
		memcpy(name, path, len);
		name[len] = '\0';
		alike = NULL;
		LIST_FOREACH(p, place_bucket(fs, n, name), next)
			if (p->dir == n && strcasecmp(p->name, name) == 0) {
				if (tell != NULL && path[len] == '\0' && dir_path(fs, n, p->name, buf, sizeof(buf), &known) == 0)
					tell(arg, known);
				alike = p;
				if (strcmp(p->name, name) == 0 && (tell == NULL || path[len] != '\0'))
					break;
			}
		if (p == NULL && (tell == NULL || (p = alike) == NULL))
			return (NULL);
		n = p->node;
	}
	return (p);
}

bool
fuse_server_let_go(struct fuse_server *fs)
{
	struct node *n, *next;
	bool more = false;

	pthread_mutex_lock(&fs->lock);
	TAILQ_FOREACH_SAFE(n, &fs->by_age, by_age, next)
		if (n->left && n->long_ago)
			keep_no_more(fs, n);
		else if (n->left)
			n->long_ago = more = true;
	pthread_mutex_unlock(&fs->lock);
	return (more);
}

void
fuse_server_alike(struct fuse_server *fs, const char *path, void (*tell)(void *, const char *), void *arg)
{
	pthread_mutex_lock(&fs->lock);
	known_by(fs, path, tell, arg);
	pthread_mutex_unlock(&fs->lock);
}

enum fuse_stale
fuse_server_stale(struct fuse_server *fs, const char *path, unsigned *wait)
{
	enum fuse_stale what = FUSE_STALE_NAME;
	struct place *p;
	struct node *n;
	struct stat st;
	bool there = fstatat(fs->top, path, &st, AT_SYMLINK_NOFOLLOW) == 0;

	pthread_mutex_lock(&fs->lock);
	if ((p = known_by(fs, path, NULL, NULL)) == NULL) {
		pthread_mutex_unlock(&fs->lock);
		return (FUSE_STALE_NOTHING);
	}
	n = p->node;
	if (there && st.st_dev == n->dev && st.st_ino == n->ino && (st.st_mode & S_IFMT) == n->type) {
		if (n->type != S_IFREG)
			what = FUSE_STALE_NOTHING;
		else if (!TAILQ_EMPTY(&n->handles))
			what = FUSE_STALE_CONTENTS;
		else
			/* It has one set of contents for each number that we give a file. */
			node_lose(n);
	}
	if (what != FUSE_STALE_NOTHING) {
		uint64_t now = now_ms();

		if (n->held_until > now)
			*wait = MAX(*wait, (unsigned)(n->held_until - now));
		n->ask_until = MAX(n->held_until, now) + STILL_ASKS;
	}
	if (what == FUSE_STALE_NAME && !p->forget) {
		p->forget = true;
		n->forget++;
	}
	pthread_mutex_unlock(&fs->lock);
	return (what);
}

void
fuse_server_known(struct fuse_server *fs, void (*tell)(void *, const char *), void *arg)
{
	char buf[PATH_MAX + 1];
	const char *path;
	struct place *p;

	pthread_mutex_lock(&fs->lock);
	for (int i = 0; i < BUCKETS; i++)
		LIST_FOREACH(p, &fs->by_place[i], next)
			if (dir_path(fs, p->dir, p->name, buf, sizeof(buf), &path) == 0)
				tell(arg, path);
	pthread_mutex_unlock(&fs->lock);
}

void
fuse_server_count(struct fuse_server *fs, unsigned *handles, unsigned *nodes)
{
	pthread_mutex_lock(&fs->lock);
	*handles = fs->nhandles;
	*nodes = fs->nnodes - 1;
	pthread_mutex_unlock(&fs->lock);
}

struct fuse_server *
fuse_server_open(const char *path, const struct fuse_options *options)
{
	struct fuse_server *fs = calloc(1, sizeof(*fs));
	struct rlimit files;
	int e;

	if (fs == NULL)
		return (NULL);
	fs->opt = *options;
	fs->by_id = calloc(BUCKETS, sizeof(*fs->by_id));
	fs->by_file = calloc(BUCKETS, sizeof(*fs->by_file));
	fs->by_place = calloc(BUCKETS, sizeof(*fs->by_place));
	fs->next_id = FUSE_ROOT;
	TAILQ_INIT(&fs->by_age);
	pthread_rwlock_init(&fs->paths, NULL);
	pthread_mutex_init(&fs->lock, NULL);
	fs->top = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fs->by_id == NULL || fs->by_file == NULL || fs->by_place == NULL || fs->top < 0 || fstat(fs->top, &fs->top_stat) != 0 ||
	    (fs->root = node_new(fs, &fs->top_stat)) == NULL) {
		e = errno;
		if (fs->top >= 0)
			close(fs->top);
		free(fs->by_id);
		free(fs->by_file);
		free(fs->by_place);
		free(fs);
		errno = e;
		return (NULL);
	}
	fs->root->refs = 1;
	fs->owner = geteuid();
	fs->owner_group = (gid_t)-1;
	/* What root makes for the guest should be the user's who owns the folder. */
	if (fs->owner == 0 && fs->top_stat.st_uid != 0) {
		fs->owner = fs->top_stat.st_uid;
		fs->owner_group = fs->top_stat.st_gid;
		fs->adopt = true;
	}
	fs->umask = umask(077);
	umask(fs->umask);

	if (getrlimit(RLIMIT_NOFILE, &files) == 0 && files.rlim_cur < MOST_HANDLES) {
		rlim_t had = files.rlim_cur;

		files.rlim_cur = MIN(files.rlim_max, MOST_HANDLES);
		if (setrlimit(RLIMIT_NOFILE, &files) != 0) {
			files.rlim_cur = MIN(files.rlim_max, 10240);
			if (setrlimit(RLIMIT_NOFILE, &files) != 0)
				files.rlim_cur = had;
		}
	}
#ifdef __APPLE__
	int most;
	size_t size = sizeof(most);

	/* setrlimit() takes more than a process then gets. */
	if (sysctlbyname("kern.maxfilesperproc", &most, &size, NULL, 0) == 0)
		files.rlim_cur = MIN(files.rlim_cur, (rlim_t)most);
#endif
	fs->most_handles = files.rlim_cur > 2 * FILES_TO_SPARE ? (unsigned)MIN(files.rlim_cur - FILES_TO_SPARE, MOST_HANDLES) :
		(unsigned)files.rlim_cur / 2;
	return (fs);
}

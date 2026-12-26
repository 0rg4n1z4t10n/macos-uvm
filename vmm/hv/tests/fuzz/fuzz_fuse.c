/*
 * A guest that sends well-formed FUSE requests in any order, with names that try to leave the folder, numbers from earlier
 * replies, and arguments of any value and length. What is next to the folder has to stay as it is.
 */
#include "../testvm.h"
#include "../fuse.h"
#include "fuzz.h"
#include <dirent.h>
#include <fcntl.h>
#include <ftw.h>
#include <signal.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

static char base[64];
static struct fuse_server *fs;
static struct fuse_scratch scratch;
static struct timespec outside_time;

static const char *
at(const char *name)
{
	static char path[2][128];
	static int n;

	n ^= 1;
	snprintf(path[n], sizeof(path[n]), "%s/%s", base, name);
	return (path[n]);
}

static int
drop(const char *path, const struct stat *st, int flag, struct FTW *f)
{
	(void)st, (void)flag;
	if (f->level > 0)
		(void)remove(path);
	return (0);
}

/* The guest may have closed a folder to its owner, too. */
static int
unlock(const char *path, const struct stat *st, int flag, struct FTW *f)
{
	(void)f;
	if (flag == FTW_D || flag == FTW_DNR)
		(void)chmod(path, 0755);
	if (flag == FTW_DNR && (st->st_mode & 0700) != 0700)
		nftw(path, unlock, 16, FTW_PHYS);
	return (0);
}

static void
file(const char *name, const char *text)
{
	FILE *f = fopen(at(name), "w");

	CHECK(f != NULL && fputs(text, f) >= 0 && fclose(f) == 0);
}

static void
folder_new(void)
{
	nftw(at("top"), unlock, 16, FTW_PHYS);
	nftw(at("top"), drop, 16, FTW_DEPTH | FTW_PHYS);
	CHECK(mkdir(at("top/d"), 0755) == 0);
	file("top/f", "0123456789");
	file("top/d/g", "");
	CHECK(symlink("../outside", at("top/l")) == 0);
	CHECK(symlink("../../outside/secret", at("top/d/s")) == 0);
}

static void
cleanup(void)
{
	nftw(base, unlock, 16, FTW_PHYS);
	nftw(base, drop, 16, FTW_DEPTH | FTW_PHYS);
	rmdir(base);
}

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	struct fuse_options o = { .cache_ms = 100 };
	struct rlimit size = { 1 << 20, 1 << 20 };
	struct stat st;

	(void)argc, (void)argv;
	fuzz_quiet();
	snprintf(base, sizeof(base), "%s/fuzz-fuse-XXXXXX", access("/dev/shm", W_OK) == 0 ? "/dev/shm" : "/tmp");
	CHECK(mkdtemp(base) != NULL && mkdir(at("top"), 0755) == 0 && mkdir(at("outside"), 0755) == 0);
	atexit(cleanup);
	file("outside/secret", "secret");
	CHECK(stat(at("outside"), &st) == 0);
	outside_time = st.st_mtim;
	CHECK(setrlimit(RLIMIT_FSIZE, &size) == 0);
	CHECK((fs = fuse_server_open(at("top"), &o)) != NULL);
	return (0);
}

static uint64_t nodes[16], handles[8];

static size_t
name(struct in *in, char *to)
{
	static const char *const names[] = { "f", "d", "l", "s", "g", "x", "y", ".", "..", "", "../outside", "l/secret", "d/g",
		"/etc/passwd", "user.a", "security.x" };
	uint8_t n = in8(in);

	if (n < 0xf0) {
		strcpy(to, names[n & 15]);
		return (strlen(to) + 1);
	}
	n = in8(in);
	in_bytes(in, to, n);
	return (n);
}

int
LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct in in = { data, data + size };
	static uint8_t request[70000], reply[70000];
	unsigned h, n;
	struct stat st;

	/* libFuzzer took it. */
	signal(SIGXFSZ, SIG_IGN);
	fuse_server_reset(fs);
	folder_new();
	for (int i = 0; i < 16; i++)
		nodes[i] = 1;
	memset(handles, 0, sizeof(handles));

	for (int steps = 0; in_left(&in) && steps < 200; steps++) {
		uint8_t what = in8(&in), pick = in8(&in), op = in8(&in);
		struct fin *f = (void *)request;
		uint8_t *arg = request + sizeof(*f);
		size_t len = 0, room = sizeof(reply);
		uint64_t node = nodes[pick & 15], other = nodes[pick >> 4], fh = handles[pick >> 5];

		if (what & 0x80)
			op = (const uint8_t[]){ LOOKUP, CREATE, OPEN, OPENDIR, READDIRPLUS, RENAME, LINK, WRITE, READ, UNLINK, MKDIR,
				SETATTR, SYMLINK, RMDIR, RENAME2, LOOKUP }[op & 15];
		memset(arg, 0, 256);
		switch (op) {
		case LOOKUP: case UNLINK: case RMDIR: case REMOVEXATTR:
			len = name(&in, (char *)arg);
			break;
		case FORGET:
			memcpy(arg, &(uint64_t){ in8(&in) }, 8);
			len = 8;
			break;
		case SYMLINK:
			len = name(&in, (char *)arg);
			len += name(&in, (char *)arg + len);
			break;
		case CREATE: case MKNOD: case MKDIR: case SETXATTR: case GETXATTR:
			len = op == CREATE || op == MKNOD ? 16 : 8;
			in_bytes(&in, arg, len);
			if (op == SETXATTR && (what & 1))
				memcpy(arg, &(uint32_t){ in8(&in) }, 4);
			len += name(&in, (char *)arg + len);
			if (op == SETXATTR)
				len += in8(&in);
			break;
		case RENAME: case RENAME2: case LINK:
			memcpy(arg, &other, 8);
			len = op == RENAME2 ? 16 : 8;
			if (op == RENAME2)
				arg[8] = in8(&in) & 7;
			len += name(&in, (char *)arg + len);
			if (op != LINK)
				len += name(&in, (char *)arg + len);
			break;
		case READ: case WRITE: case READDIR: case READDIRPLUS: case RELEASE: case RELEASEDIR: case FSYNC: case FALLOCATE: case LSEEK: {
			struct fio io = { .fh = fh, .offset = in16(&in), .size = in16(&in) };

			if (op == LSEEK)
				io.size = 3 + (io.size & 1);
			if ((op == READDIR || op == READDIRPLUS) && (what & 1))
				io.offset &= 7;
			if (what & 0x40)
				in_bytes(&in, &io.offset, 8);
			len = sizeof(io);
			memcpy(arg, &io, sizeof(io));
			if (op == WRITE)
				len += io.size;
			break;
		}
		case SETATTR:
			in_bytes(&in, arg, 88);
			memcpy(arg, &(uint32_t){ in16(&in) }, 4);
			memcpy(arg + 8, &fh, 8);
			if (what & 1)
				memcpy(arg + 16, &(uint64_t){ in16(&in) }, 8);
			len = 88;
			break;
		case INIT:
			memcpy(arg, &(struct finit){ 7, in8(&in), 0, in32(&in) }, 16);
			len = 16;
			break;
		case SYNCFS:
			continue;
		default:
			len = in8(&in);
			in_bytes(&in, arg, len);
		}
		if (what & 0x20)
			len = len * in8(&in) / 255;
		if (what & 0x10)
			room = in16(&in);
		*f = (struct fin){ .len = (uint32_t)(sizeof(*f) + len), .opcode = op, .unique = 1, .nodeid = node };

		size_t cut = in8(&in);
		struct iovec i[2] = { { request, MIN(cut, f->len) }, { request + MIN(cut, f->len), f->len - MIN(cut, f->len) } };
		struct iovec o[2] = { { reply, MIN(16, room) }, { reply + MIN(16, room), room - MIN(16, room) } };
		size_t got = fuse_server_request(fs, &scratch, i, 2, o, 2);
		struct fout *head = (void *)reply;

		CHECK(got <= room && (got == 0 || (got >= 16 && head->len == got && head->error <= 0 && head->error > -134)));
		if (got <= 16)
			continue;
		if (op == LOOKUP || op == CREATE || op == MKDIR || op == MKNOD || op == SYMLINK || op == LINK) {
			nodes[steps & 15] = ((struct fentry *)(reply + 16))->nodeid;
			if (op == CREATE)
				handles[steps & 7] = ((struct fcreated *)(reply + 16))->open.fh;
		} else if (op == OPEN || op == OPENDIR)
			handles[steps & 7] = ((struct fopen_out *)(reply + 16))->fh;
		else if (op == READ && got >= 22)
			CHECK(memcmp(reply + 16, "secret", 6) != 0);
	}
	fuse_server_reset(fs);
	fuse_server_count(fs, &h, &n);
	CHECK(h == 0 && n == 0);
	CHECK(stat(at("outside"), &st) == 0 && st.st_mtim.tv_sec == outside_time.tv_sec && st.st_mtim.tv_nsec == outside_time.tv_nsec &&
	    (st.st_mode & 07777) == 0755);
	CHECK(lstat(at("outside/secret"), &st) == 0 && st.st_size == 6 && st.st_nlink == 1 && (st.st_mode & 07777) == 0644);
	return (0);
}

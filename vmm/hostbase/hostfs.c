/* Makes the boot disk of a microVM from files of the Mac it runs on, without mounting anything,
 * without root, and without changing the Mac.
 *
 *   hostfs map   SPEC OUT.map     a disk whose file contents stay where they are: OUT.map holds the
 *                                 folders, names and sizes, and says which host file each block is in.
 *                                 uvm-vmm reads it as a disk (block_if.c).
 *   hostfs image SPEC OUT.img     the same disk with the contents copied in, for any Mac
 *   hostfs copy  IN.map OUT.img [SHA256SUMS]   the second from the first, and the hashes of the files it took
 *   hostfs sums  IN.map SHA256SUMS   only those hashes
 *   hostfs list  IN.map           the host files a map refers to
 *   hostfs clean DISK.img         takes what was deleted out of a disk's free space (hfsclean.c)
 *
 * SPEC is a list of lines with fields separated by tabs; a later line replaces what an earlier one made:
 *   volume NAME
 *   room MEGABYTES                    free space, for a guest that writes to the volume; takes none in the file
 *   journal                           the volume has an empty journal of 8 MB, as macOS's own disks do
 *   tree HOST_FOLDER GUEST_FOLDER [all]  everything below, on the same volume, that everyone may read,
 *                                     or with "all" that we may
 *   file HOST_FILE GUEST_FILE [MODE]  owned by root
 *   cache HOST_FOLDER GUEST_FOLDER    macOS's library cache, with a smaller signature (see sign_cache)
 *   dir GUEST_FOLDER [MODE]
 *   link GUEST_FILE TARGET
 *   drop GUEST_PATH
 *   skip HOST_FOLDER                  trees taken from here on leave it out (a firmlink, which leads to another volume)
 *   system                            what is there now makes "system", the hash of what macOS gave (names, modes, owners, sizes), whatever follows;
 *                                     without this line, all that isn't ours at the end
 *   ours                              from here on a map holds the contents of files up to 8 MB itself
 *   owner root                        from here on everything taken belongs to root, for a source mounted without owners
 *   protected folders                 a file that goes into a folder of macOS's that SIP protects is protected too, as launchd asks of its list
 *
 * The disk has one HFS+ volume, which macOS's kernel can start from and which is simple enough to be
 * written in one pass: every file is one run of blocks. The same input gives the same bytes. */
#define _GNU_SOURCE
#define _DARWIN_C_SOURCE
#define _FILE_OFFSET_BITS 64
#include "hostfs.h"
#include "names.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#ifdef __APPLE__
#include <sys/mount.h>
#else
#include <sys/vfs.h>
#endif
#include <sys/stat.h>
#include <unistd.h>

#define BLOCK 4096u
#define NODE 8192u
#define PAGE 4096u
#define PART_START (1u << 20)
#define HFS_EPOCH 2082844800u
#define ROOT_ID 2
#define FIRST_ID 16

#ifdef __APPLE__
#define MTIME_NS(st) ((uint64_t)(st).st_mtimespec.tv_sec * 1000000000u + (uint64_t)(st).st_mtimespec.tv_nsec)
#else
#define MTIME_NS(st) ((uint64_t)(st).st_mtim.tv_sec * 1000000000u + (uint64_t)(st).st_mtim.tv_nsec)
#endif

struct item {
	struct item *parent, *child, *next;
	char *name, *host, *target;
	uint8_t *head, *tail;       /* what the first PAGE bytes and those from TAIL_AT on are instead */
	uint8_t *page;              /* what the PAGE bytes from PAGE_AT on are instead */
	uint64_t size, mtime, inode, host_size, tail_at, page_at;
	uint32_t id, uid, gid, block, children;
	mode_t mode;
	bool restricted, ours;
};

static char volume[256] = "uvm";
static uint32_t room;           /* in blocks */
static struct item *root;
static struct item *journal, *journal_info;     /* files without contents of their own; put_journal() writes the start of each */
static bool all_root;
static bool ours;               /* what the spec adds from now on is ours, not macOS's */
static bool protect;            /* a file of ours in one of macOS's protected folders is protected like them */
static bool changed_cache;      /* an image with changed code of Apple's says so, in /usr/local/uvm/changed and in what's printed */
static uint64_t skipped_private, skipped_names, nfiles, nfolders, nlinks;

static void die(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	fputs("hostfs: ", stderr);
	vfprintf(stderr, fmt, ap);
	fputc('\n', stderr);
	va_end(ap);
	exit(1);
}

static void *need(void *p)
{
	if (p == NULL)
		die("out of memory");
	return p;
}

enum { JOURNAL = 8 << 20, JOURNAL_SECTOR = 512 };

/* The tree */

static struct item *find(struct item *dir, const char *name, size_t len)
{
	for (struct item *i = dir->child; i; i = i->next)
		if (strlen(i->name) == len && !strncasecmp(i->name, name, len))
			return i;
	return NULL;
}

static struct item *add(struct item *dir, const char *name, size_t len, mode_t mode)
{
	struct item *i = need(calloc(1, sizeof *i));
	i->name = need(strndup(name, len));
	i->parent = dir;
	i->mode = mode;
	i->ours = ours;
	i->next = dir->child;
	dir->child = i;
	return i;
}

static void drop(struct item *gone)
{
	struct item **at = &gone->parent->child;
	while (*at != gone)
		at = &(*at)->next;
	*at = gone->next;
}

/* The item at PATH, made (with the folders above it) if it isn't there and MODE isn't 0. */
static struct item *at_path(const char *path, mode_t mode)
{
	struct item *i = root;
	while (*(path += strspn(path, "/"))) {
		size_t len = strcspn(path, "/");
		bool last = path[len + strspn(path + len, "/")] == 0;
		struct item *next = find(i, path, len);
		if (!S_ISDIR(i->mode))
			die("%s: %s is not a folder", path, i->name);
		if (next && last && mode && !(S_ISDIR(mode) && S_ISDIR(next->mode))) {
			drop(next);
			next = NULL;
		}
		if (!next && !mode)
			return NULL;
		i = next ? next : add(i, path, len, last ? mode : S_IFDIR | 0755);
		path += len;
	}
	return i;
}

static uint32_t next_char(const char **at)
{
	const unsigned char *p = (const unsigned char *)*at;
	int more = *p < 0x80 ? 0 : (*p & 0xe0) == 0xc0 ? 1 : (*p & 0xf0) == 0xe0 ? 2 : -1;
	if (more < 0)
		return 0xfffd;
	uint32_t c = more == 0 ? *p : *p & (0x3f >> more);
	for (int i = 1; i <= more; i++) {
		if ((p[i] & 0xc0) != 0x80)
			return 0xfffd;
		c = c << 6 | (p[i] & 0x3f);
	}
	*at += more + 1;
	return c;
}

/* OUT gets a name as HFS+ keeps it, up to three times as long. False for one with letters whose order on the disk isn't known here: only letters without a capital form are, but for ASCII's. */
static bool hfs_name(const char *name, char *to)
{
	while (*name) {
		uint32_t c[2] = {next_char(&name), 0};
		for (size_t i = 0; i < sizeof PARTS / sizeof *PARTS; i++)
			if (PARTS[i].whole == c[0]) {
				c[1] = PARTS[i].mark;
				c[0] = PARTS[i].letter;
				break;
			}
		for (int i = 0; i < 2 && c[i]; i++) {
			uint32_t x = c[i];
			if (!((x >= 0x20 && x < 0x7f) || (x >= 0x300 && x < 0x370) || (x >= 0x3000 && x < 0x3100) || (x >= 0x3400 && x < 0xa000)))
				return false;
			if (x < 0x80)
				*to++ = (char)x;
			else if (x < 0x800) {
				*to++ = (char)(0xc0 | x >> 6);
				*to++ = (char)(0x80 | (x & 0x3f));
			} else {
				*to++ = (char)(0xe0 | x >> 12);
				*to++ = (char)(0x80 | (x >> 6 & 0x3f));
				*to++ = (char)(0x80 | (x & 0x3f));
			}
		}
	}
	*to = 0;
	return true;
}

static void take_stat(struct item *i, const struct stat *st)
{
	i->mode = st->st_mode;
	i->uid = all_root ? 0 : st->st_uid;
	i->gid = all_root ? 0 : st->st_gid;
#ifdef SF_RESTRICTED
	i->restricted = st->st_flags & SF_RESTRICTED;
#endif
	i->mtime = MTIME_NS(*st);
	i->inode = st->st_ino;
	i->size = i->host_size = S_ISREG(st->st_mode) ? (uint64_t)st->st_size : 0;
}

/* Folders are read by several threads, each one by one thread, which alone touches the items in it. Most of the time goes to
 * waiting for the disk: a whole macOS has 158,000 folders. HOSTFS_WALKERS=N asks for another number. */
#define WALKERS 32
struct job {
	struct job *next;
	struct item *dir;
	char *host;
};
static struct {
	struct job *first;
	uint64_t open;
	dev_t dev;
	struct statfs volume;
	bool all;
	pthread_mutex_t lock;
	pthread_cond_t more;
} walk = {.lock = PTHREAD_MUTEX_INITIALIZER, .more = PTHREAD_COND_INITIALIZER};
static char **skips;        /* host folders not to go into: those of the system volume that lead to the Data volume */
static size_t nskips;

static void add_job(struct item *dir, char *host)
{
	struct job *j = need(malloc(sizeof *j));
	*j = (struct job){walk.first, dir, host};
	walk.first = j;
	walk.open++;
}

/* macOS keeps some files from programs that by their mode may read them. */
static bool opens(int dir, const char *name)
{
	int fd = openat(dir, name, O_RDONLY | O_NONBLOCK);
	if (fd >= 0)
		close(fd);
	return fd >= 0;
}

/* In a folder that was empty before, no name has to be looked up, which makes a large one fast. A Mac's Data volume has the
 * same st_dev as its system volume, but not the same f_fsid. */
static void take_folder(struct item *dir, const char *host)
{
	DIR *d = opendir(host);
	bool fresh = dir->child == NULL;
	struct item *folders = NULL;
	struct statfs volume_of;
	uint64_t private = 0, names = 0;
	if (d == NULL) {
		__atomic_add_fetch(&skipped_private, 1, __ATOMIC_RELAXED);
		return;
	}
	if (fstatfs(dirfd(d), &volume_of) < 0 || memcmp(&volume_of.f_fsid, &walk.volume.f_fsid, sizeof volume_of.f_fsid)) {
		closedir(d);
		return;
	}
	for (struct dirent *e; (e = readdir(d));) {
		struct stat st;
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..") || fstatat(dirfd(d), e->d_name, &st, AT_SYMLINK_NOFOLLOW) < 0)
			continue;
		char name[3 * sizeof e->d_name];
		if (!hfs_name(e->d_name, name)) {
			names++;
			continue;
		}
		if (st.st_dev != walk.dev || !(S_ISDIR(st.st_mode) || S_ISREG(st.st_mode) || S_ISLNK(st.st_mode)))
			continue;
		if (!S_ISLNK(st.st_mode) && (walk.all ? !opens(dirfd(d), e->d_name)
		    : (~st.st_mode & (S_ISDIR(st.st_mode) ? 0005 : 0004)) != 0)) {
			private++;
			continue;
		}
		size_t len = strlen(host) + strlen(e->d_name) + 2, skip = 0;
		char *path = need(malloc(len));
		snprintf(path, len, "%s/%s", !strcmp(host, "/") ? "" : host, e->d_name);
		while (S_ISDIR(st.st_mode) && skip < nskips && strcmp(path, skips[skip]))
			skip++;
		if (S_ISDIR(st.st_mode) && skip < nskips) {
			free(path);
			continue;
		}
		struct item *i = fresh ? NULL : find(dir, name, strlen(name));
		if (i && !(S_ISDIR(st.st_mode) && S_ISDIR(i->mode))) {
			drop(i);
			i = NULL;
		}
		if (!i)
			i = add(dir, name, strlen(name), 0);
		take_stat(i, &st);
		if (S_ISLNK(st.st_mode)) {
			char target[4096];
			ssize_t n = readlinkat(dirfd(d), e->d_name, target, sizeof target);
			if (n < 0)
				die("%s/%s: %s", host, e->d_name, strerror(errno));
			i->target = need(strndup(target, (size_t)n));
			free(path);
		} else
			i->host = path;
		if (S_ISDIR(st.st_mode))
			folders = i;
	}
	closedir(d);
	__atomic_add_fetch(&skipped_private, private, __ATOMIC_RELAXED);
	__atomic_add_fetch(&skipped_names, names, __ATOMIC_RELAXED);
	if (!folders)
		return;
	pthread_mutex_lock(&walk.lock);
	for (struct item *i = dir->child; i; i = i->next)
		if (S_ISDIR(i->mode) && i->host) {
			add_job(i, i->host);
			i->host = NULL;
		}
	pthread_cond_broadcast(&walk.more);
	pthread_mutex_unlock(&walk.lock);
}

static void *walker(void *arg)
{
	pthread_mutex_lock(&walk.lock);
	while (walk.open) {
		struct job *j = walk.first;
		if (!j) {
			pthread_cond_wait(&walk.more, &walk.lock);
			continue;
		}
		walk.first = j->next;
		pthread_mutex_unlock(&walk.lock);
		take_folder(j->dir, j->host);
		free(j->host);
		free(j);
		pthread_mutex_lock(&walk.lock);
		if (--walk.open == 0)
			pthread_cond_broadcast(&walk.more);
	}
	pthread_mutex_unlock(&walk.lock);
	return arg;
}

static void take_tree(struct item *dir, const char *host, dev_t dev, bool all)
{
	pthread_t threads[WALKERS];
	const char *want = getenv("HOSTFS_WALKERS");
	int n = want ? atoi(want) : WALKERS;
	n = n < 1 ? 1 : n > WALKERS ? WALKERS : n;
	walk.dev = dev;
	if (statfs(host, &walk.volume) < 0)
		die("%s: %s", host, strerror(errno));
	walk.all = all;
	add_job(dir, need(strdup(host)));
	for (int i = 0; i < n; i++)
		if (pthread_create(&threads[i], NULL, walker, NULL))
			die("no thread to read folders with");
	for (int i = 0; i < n; i++)
		pthread_join(threads[i], NULL);
}

/* SHA-256 (FIPS 180-4) */
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
typedef CC_SHA256_CTX sha;
static void sha_begin(sha *s) { CC_SHA256_Init(s); }
static void sha_add(sha *s, const uint8_t *data, size_t len) { CC_SHA256_Update(s, data, (CC_LONG)len); }
static void sha_end(sha *s, uint8_t hash[32]) { CC_SHA256_Final(hash, s); }
#else
typedef struct {
	uint32_t h[8];
	uint64_t len;
	uint8_t block[64];
} sha;

static uint32_t sha_k[64], sha_first[8];

/* The first 32 bits of the fractions of the primes' cube and square roots. */
__attribute__((constructor)) static void sha_constants(void)
{
	for (uint32_t n = 0, p = 2; n < 64; p++) {
		bool prime = true;
		for (uint32_t d = 2; d * d <= p; d++)
			prime &= p % d != 0;
		if (!prime)
			continue;
		for (int root = 3; root >= 2; root--) {
			unsigned __int128 low = 0, high = (unsigned __int128)1 << 40;
			while (high - low > 1) {
				unsigned __int128 mid = (low + high) / 2;
				bool under = root == 3 ? mid * mid <= (((unsigned __int128)p << 96) - 1) / mid : mid * mid <= (unsigned __int128)p << 64;
				*(under ? &low : &high) = mid;
			}
			if (root == 3)
				sha_k[n] = (uint32_t)low;
			else if (n < 8)
				sha_first[n] = (uint32_t)low;
		}
		n++;
	}
}

static void sha_block(uint32_t h[8], const uint8_t *block)
{
	uint32_t w[64], v[8];
	for (int i = 0; i < 16; i++)
		w[i] = (uint32_t)block[4 * i] << 24 | (uint32_t)block[4 * i + 1] << 16 | (uint32_t)block[4 * i + 2] << 8 | block[4 * i + 3];
#define ROR(x, n) ((x) >> (n) | (x) << (32 - (n)))
	for (int i = 16; i < 64; i++)
		w[i] = w[i - 16] + w[i - 7] + (ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ w[i - 15] >> 3) +
		    (ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ w[i - 2] >> 10);
	memcpy(v, h, sizeof v);
	for (int i = 0; i < 64; i++) {
		uint32_t a = v[7] + (ROR(v[4], 6) ^ ROR(v[4], 11) ^ ROR(v[4], 25)) + ((v[4] & v[5]) ^ (~v[4] & v[6])) + sha_k[i] + w[i];
		uint32_t b = (ROR(v[0], 2) ^ ROR(v[0], 13) ^ ROR(v[0], 22)) + ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]));
		memmove(v + 1, v, 7 * sizeof *v);
		v[4] += a;
		v[0] = a + b;
	}
	for (int i = 0; i < 8; i++)
		h[i] += v[i];
}

static void sha_begin(sha *s)
{
	*s = (sha){0};
	memcpy(s->h, sha_first, sizeof s->h);
}

static void sha_add(sha *s, const uint8_t *data, size_t len)
{
	for (size_t n; len; data += n, len -= n, s->len += n) {
		size_t have = s->len % 64;
		if (!have && len >= 64) {
			sha_block(s->h, data);
			n = 64;
			continue;
		}
		n = len < 64 - have ? len : 64 - have;
		memcpy(s->block + have, data, n);
		if (have + n == 64)
			sha_block(s->h, s->block);
	}
}

static void sha_end(sha *s, uint8_t hash[32])
{
	uint64_t bits = s->len * 8;
	uint8_t end[72] = {0x80};
	size_t pad = 1 + (119 - s->len % 64) % 64;
	for (int i = 0; i < 8; i++)
		end[pad + (size_t)i] = (uint8_t)(bits >> (56 - 8 * i));
	sha_add(s, end, pad + 8);
	for (int i = 0; i < 32; i++)
		hash[i] = (uint8_t)(s->h[i / 4] >> (24 - 8 * (i % 4)));
}
#endif

static void sha256(const uint8_t *data, size_t len, uint8_t out_hash[32])
{
	sha s;
	sha_begin(&s);
	sha_add(&s, data, len);
	sha_end(&s, out_hash);
}

static uint32_t get32(const uint8_t *p)
{
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static uint8_t *put32(uint8_t *p, uint32_t v)
{
	for (int i = 0; i < 4; i++)
		p[i] = (uint8_t)(v >> (24 - 8 * i));
	return p + 4;
}

static uint32_t get32le(const uint8_t *p)
{
	return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint64_t get64le(const uint8_t *p)
{
	uint64_t v = 0;
	for (int i = 7; i >= 0; i--)
		v = v << 8 | p[i];
	return v;
}

static bool read_at(int fd, void *to, size_t len, uint64_t at)
{
	for (ssize_t n; len; to = (char *)to + n, len -= (size_t)n, at += (uint64_t)n)
		if ((n = pread(fd, to, len, (off_t)at)) <= 0)
			return false;
	return true;
}

/* The kernel reads the signature of the whole library cache before the first program starts: 32 bytes for
 * each 4 KB of it. A signature with the first 20 bytes of each hash is one the kernel knows as well, and
 * can be made from the old one without reading the cache: only the first page changes, which notes the
 * signature's length. vmm/recovery/resign.py does the same to a copy of the file.
 * Only the part up to the end of the code has hashes (a "scatter" range), with CACHE_HASHES=all the whole file: the
 * kernel takes other pages unchecked, as long as nobody runs them. It gives the page after the range the next hash,
 * so there is one more.
 * With CACHE_HASHES=later dyld is shown a signature of one page, the file's last as dyld wants it, which covers only
 * itself. The full one is in front of it, for uvm-pid1 to hand to the kernel beside the start, and reaches up to it. The
 * ranges don't overlap, so the kernel takes both. The last page ends with where the full one is and how long.
 * CACHE_HASHES=all,later does both. The kernel maps a cache like this only while the VMM has its check off
 * (cache_check_off() in kcboot.c), and until it has the full one kills programs with CS_ENFORCEMENT that need a page without a hash. */
static uint64_t code_pages(const uint8_t *head, uint64_t pages)
{
	uint64_t end = 0;
	uint32_t at = (uint32_t)get64le(head + 0x10), count = (uint32_t)(get64le(head + 0x10) >> 32);
	const char *which = getenv("CACHE_HASHES");
	if ((which && strstr(which, "all")) || count > (PAGE - 0x100) / 32 || at > PAGE - 32 * count)
		return pages;
	for (const uint8_t *m = head + at; m < head + at + 32 * count; m += 32)
		if (m[28] & 4 && get64le(m + 8) + get64le(m + 16) > end)
			end = get64le(m + 8) + get64le(m + 16);
	return end == 0 || end / PAGE + 1 >= pages ? pages : end / PAGE;
}

/* The first name lookup of a program has libsystem_info load libnetwork, and 212 libraries with it, 20 MB of
 * them read for the first time: 1.3 s. Libinfo's si_getaddrinfo.c uses it to wake a VPN for the name and to
 * make IPv6 addresses where a network has no IPv4, neither of which a VM behind our network has. The function
 * that loads it, _gai_load_libnetwork_once, runs through pthread_once and gives nothing back, and lookups
 * go on without the library, so here it returns at once. LIBNETWORK=1 keeps it. */
static bool in_file(const uint8_t *head, uint64_t address, uint64_t len, uint64_t *at)
{
	uint32_t maps = get32le(head + 0x10), count = get32le(head + 0x14);
	if (count > (PAGE - 0x100) / 32 || maps > PAGE - 32 * count)
		return false;
	for (const uint8_t *m = head + maps; m < head + maps + 32 * count; m += 32) {
		uint64_t start = get64le(m), size = get64le(m + 8);
		if (address >= start && len <= size && address - start <= size - len) {
			*at = get64le(m + 16) + (address - start);
			return true;
		}
	}
	return false;
}

static uint8_t *read_part(int fd, const uint8_t *head, uint64_t address, uint64_t len)
{
	uint64_t at;
	uint8_t *p = NULL;
	if (len == 0 || len > 16 << 20 || !in_file(head, address, len, &at))
		return NULL;
	p = need(malloc(len));
	if (read_at(fd, p, len, at))
		return p;
	free(p);
	return NULL;
}

static uint64_t find_library(int fd, const uint8_t *head, const char *path)
{
	uint32_t table = get32le(head + 0x1c0), count = get32le(head + 0x1c4);
	uint64_t found = 0;
	if (get32le(head + 0x10) <= 0x1c4 || count == 0 || count > 1 << 16)
		return 0;
	uint8_t *images = need(malloc(32 * (size_t)count));
	if (read_at(fd, images, 32 * (size_t)count, table))
		for (uint32_t n = 0; n < count && !found; n++) {
			char name[128] = "";
			if (pread(fd, name, sizeof name - 1, get32le(images + 32 * n + 24)) > 0 && !strcmp(name, path))
				found = get64le(images + 32 * n);
		}
	free(images);
	return found;
}

static bool quiet_lookup(int fd, const uint8_t *head, uint8_t **page, uint64_t *page_at)
{
	enum { LOADS = 16384 };
	static const char wanted[] = "/usr/lib/libnetwork.dylib";
	static const uint8_t entry[] = {0x55, 0x48, 0x89, 0xe5};
	const char *keep = getenv("LIBNETWORK");
	uint64_t library, text_at = 0, text_len = 0, strings_at = 0, strings_len = 0, name = 0, load = 0, at;
	uint8_t *macho = NULL, *text = NULL, *strings = NULL;
	bool done = false;

	if ((keep && *keep == '1') || !(library = find_library(fd, head, "/usr/lib/system/libsystem_info.dylib")) ||
	    !(macho = read_part(fd, head, library, LOADS)) || get32le(macho) != 0xfeedfacf || get32le(macho + 4) != 0x1000007)
		goto end;
	for (uint32_t c = 0, p = 32; c < get32le(macho + 16) && p <= LOADS - 72; c++) {
		uint32_t len = get32le(macho + p + 4);
		if (len < 8 || len > LOADS - p)
			goto end;
		if (get32le(macho + p) == 0x19 && !strcmp((char *)macho + p + 8, "__TEXT"))
			for (uint32_t s = 0; s < get32le(macho + p + 64) && 72 + 80 * (s + 1) <= len; s++) {
				const uint8_t *section = macho + p + 72 + 80 * s;
				if (!strncmp((const char *)section, "__text", 16))
					text_at = get64le(section + 32), text_len = get64le(section + 40);
				else if (!strncmp((const char *)section, "__cstring", 16))
					strings_at = get64le(section + 32), strings_len = get64le(section + 40);
			}
		p += len;
	}
	if (!(text = read_part(fd, head, text_at, text_len)) || !(strings = read_part(fd, head, strings_at, strings_len)))
		goto end;
	for (uint64_t n = 0; n + sizeof wanted <= strings_len; n++)
		if ((n == 0 || strings[n - 1] == 0) && !memcmp(strings + n, wanted, sizeof wanted))
			name = strings_at + n;
	int uses = 0;
	for (uint64_t n = 0; name && n + 7 <= text_len; n++)
		if (text[n] == 0x48 && text[n + 1] == 0x8d && text[n + 2] == 0x3d &&
		    text_at + n + 7 + (uint64_t)(int64_t)(int32_t)get32le(text + n + 3) == name)
			load = n, uses++;
	if (uses != 1)
		goto end;
	uint64_t start = load;
	while (start && load - start < 512 && memcmp(text + start, entry, sizeof entry))
		start--;
	if (memcmp(text + start, entry, sizeof entry) || !in_file(head, text_at + start, 1, &at) || at < PAGE)
		goto end;
	*page_at = at / PAGE * PAGE;
	*page = need(malloc(PAGE));
	if (!read_at(fd, *page, PAGE, *page_at) || (*page)[at % PAGE] != entry[0]) {
		free(*page);
		*page = NULL;
		goto end;
	}
	(*page)[at % PAGE] = 0xc3;
	fprintf(stderr, "hostfs: name lookups don't load libnetwork (%#llx, %llu bytes before its name is used)\n",
	    (unsigned long long)(text_at + start), (unsigned long long)(load - start));
	done = true;
end:
	free(macho);
	free(text);
	free(strings);
	return done;
}

static bool sign_cache(struct item *i)
{
	enum { SUPER = 0xfade0cc0, DIRECTORY = 0xfade0c02, REQUIREMENTS = 0xfade0c01, CMS = 0xfade0b01, KEEP = 20, FIXED = 88 };
	uint8_t *head = need(malloc(PAGE)), *old = NULL, hash[32], none[12];
	const uint8_t *directory = NULL;
	int fd = open(i->host, O_RDONLY);
	uint64_t at, size;
	bool done = false;

	if (fd < 0 || i->size < PAGE || !read_at(fd, head, PAGE, 0) || memcmp(head, "dyld_v1", 7))
		goto end;
	at = get64le(head + 0x28);
	size = get64le(head + 0x30);
	if (at % PAGE || at > UINT32_MAX || size < 12 || size > 64u << 20 || at + size > i->size)
		goto end;
	old = need(malloc(size));
	if (!read_at(fd, old, size, at) || get32(old) != SUPER || get32(old + 8) > (size - 12) / 8)
		goto end;
	for (uint32_t n = 0; n < get32(old + 8) && !directory; n++) {
		uint32_t where = get32(old + 12 + 8 * n + 4);
		if (where <= size - 44 && get32(old + where) == DIRECTORY && old[where + 36] == 32 && old[where + 37] == 2 && old[where + 39] == 12)
			directory = old + where;
	}
	if (!directory)
		goto end;
	uint64_t left = size - (uint64_t)(directory - old), pages = at / PAGE;
	uint32_t hashes = get32(directory + 16), name = get32(directory + 20);
	if (get32(directory + 28) != pages || hashes > left || pages * 32 > left - hashes || name >= left ||
	    !memchr(directory + name, 0, left - name))
		goto end;
	const char *which = getenv("CACHE_HASHES");
	bool later = which && strstr(which, "later");
	uint64_t covered = code_pages(head, pages), slots = covered < pages ? covered + 1 : pages;
	size_t name_len = strlen((const char *)directory + name) + 1, scatter = covered < pages || later ? 48 : 0, first = FIXED + name_len + scatter + 2 * KEEP;
	size_t length = first + slots * KEEP, total = 12 + 3 * 8 + length + 12 + 8, room = (total + PAGE - 1) / PAGE * PAGE;
	uint8_t *tail = need(calloc(1, room + PAGE)), *p = tail, *last = tail + room;
	uint64_t end = later ? at + room : at;
	for (int b = 0; b < 8; b++) {
		head[0x28 + b] = (uint8_t)(end >> 8 * b);
		head[0x30 + b] = (uint8_t)((uint64_t)(later ? PAGE : room) >> 8 * b);
	}
	uint32_t index[] = {SUPER, (uint32_t)total, 3, 0, 36, 2, (uint32_t)(36 + length), 0x10000, (uint32_t)(48 + length),
	    DIRECTORY, (uint32_t)length, 0x20400, 2, (uint32_t)first, FIXED, 2, (uint32_t)slots, (uint32_t)end, KEEP << 24 | 3 << 16 | 12,
	    0, scatter ? (uint32_t)(FIXED + name_len) : 0};
	for (size_t n = 0; n < sizeof index / sizeof *index; n++)
		p = put32(p, index[n]);
	p = tail + 36 + FIXED;
	memcpy(p, directory + name, name_len);
	p += name_len;
	if (scatter)
		put32(p, (uint32_t)covered);
	p += scatter;
	put32(put32(put32(none, REQUIREMENTS), 12), 0);
	sha256(none, sizeof none, hash);
	memcpy(p, hash, KEEP);
	p += 2 * KEEP;
	sha256(head, PAGE, hash);
	memcpy(p, hash, KEEP);
	for (uint64_t n = 1; n < slots; n++)
		memcpy(p + n * KEEP, directory + hashes + n * 32, KEEP);
	if (quiet_lookup(fd, head, &i->page, &i->page_at) && i->page_at / PAGE < slots) {
		sha256(i->page, PAGE, hash);
		memcpy(p + i->page_at / PAGE * KEEP, hash, KEEP);
		changed_cache = true;
	}
	p += slots * KEEP;
	memcpy(p, none, sizeof none);
	put32(put32(p + sizeof none, CMS), 8);
	if (later) {
		const uint32_t cd = FIXED + 8 + 48 + 3 * KEEP;
		const uint32_t own[] = {SUPER, 36 + cd + 20, 3, 0, 36, 2, 36 + cd, 0x10000, 48 + cd,
		    DIRECTORY, cd, 0x20400, 2, cd - KEEP, FIXED, 2, 1, (uint32_t)(end + PAGE), KEEP << 24 | 3 << 16 | 12, 0, FIXED + 8};
		p = last;
		for (size_t n = 0; n < sizeof own / sizeof *own; n++)
			p = put32(p, own[n]);
		p = last + 36 + FIXED;
		memcpy(p, "cache", 6);
		put32(put32(p + 8, 1), (uint32_t)(end / PAGE));
		sha256(none, sizeof none, hash);
		memcpy(p + 56, hash, KEEP);
		p = last + 36 + cd;
		memcpy(p, none, sizeof none);
		put32(put32(p + sizeof none, CMS), 8);
		for (int b = 0; b < 8; b++) {
			last[PAGE - 16 + b] = (uint8_t)(at >> 8 * b);
			last[PAGE - 8 + b] = (uint8_t)((uint64_t)total >> 8 * b);
		}
	}
	i->head = head;
	i->tail = tail;
	i->tail_at = at;
	i->size = at + room + (later ? PAGE : 0);
	done = true;
end:
	if (!done)
		free(head);
	free(old);
	if (fd >= 0)
		close(fd);
	return done;
}

/* Ours are few and small, and may be gone or another version when the disk is used. */
#define OWN_MAX (8u << 20)
static void keep_contents(struct item *i, const char *path)
{
	int fd = open(path, O_RDONLY);
	i->tail = need(malloc(i->size + 1));
	if (fd < 0 || !read_at(fd, i->tail, i->size, 0))
		die("%s can't be read", path);
	close(fd);
}

static int by_bytes(const void *a, const void *b)
{
	return strcmp((*(struct item *const *)a)->name, (*(struct item *const *)b)->name);
}

/* What macOS gave the disk, whatever we add: every Mac with the same system volume gets the same value. Times are left out, as they say nothing
 * about a file, and the order in which a folder's names are read too. */
static uint8_t macos_id[32];
static bool macos_known;

static void host_identity(const struct item *dir, sha *s)
{
	size_t n = 0, k = 0;
	const struct item **list;
	for (const struct item *i = dir->child; i; i = i->next)
		n += !i->ours;
	list = need(malloc((n + 1) * sizeof *list));
	for (const struct item *i = dir->child; i; i = i->next)
		if (!i->ours)
			list[k++] = i;
	qsort(list, n, sizeof *list, by_bytes);
	for (k = 0; k < n; k++) {
		const struct item *i = list[k];
		uint64_t facts[] = {i->mode, i->uid, i->gid, i->host_size, i->restricted, strlen(i->name)};
		sha_add(s, (const uint8_t *)facts, sizeof facts);
		sha_add(s, (const uint8_t *)i->name, strlen(i->name));
		if (i->target)
			sha_add(s, (const uint8_t *)i->target, strlen(i->target) + 1);
		if (S_ISDIR(i->mode))
			host_identity(i, s);
	}
	free(list);
	sha_add(s, (const uint8_t *)"..", 3);
}

static void know_macos(void)
{
	sha s;
	if (macos_known)
		return;
	sha_begin(&s);
	host_identity(root, &s);
	sha_end(&s, macos_id);
	macos_known = true;
}

static void read_spec(const char *path)
{
	FILE *f = fopen(path, "r");
	char *line = NULL;
	size_t cap = 0;
	ssize_t n;
	int number = 0;
	if (f == NULL)
		die("%s: %s", path, strerror(errno));
	while ((n = getline(&line, &cap, f)) >= 0) {
		char *field[4] = {NULL}, *rest = line;
		struct stat st;
		number++;
		line[strcspn(line, "\n")] = 0;
		if (*line == 0 || *line == '#')
			continue;
		for (int i = 0; i < 4 && rest; i++)
			field[i] = strsep(&rest, "\t");
		const char *what = field[0], *a = field[1], *b = field[2];
		mode_t mode = (mode_t)strtoul(field[3] ? field[3] : !strcmp(what, "dir") && b ? b : "0", NULL, 8);
		if (!strcmp(what, "ours")) {
			ours = true;
			continue;
		}
		if (!strcmp(what, "journal")) {
			(journal_info = at_path("/.journal_info_block", S_IFREG | 0400))->size = BLOCK;
			(journal = at_path("/.journal", S_IFREG | 0400))->size = JOURNAL;
			journal_info->ours = journal->ours = true;
			continue;
		}
		if (!strcmp(what, "system")) {
			know_macos();
			continue;
		}
		if (!a || ((!strcmp(what, "tree") || !strcmp(what, "cache") || !strcmp(what, "file") || !strcmp(what, "link")) && !b))
			die("%s:%d: a field is missing", path, number);
		if (!strcmp(what, "skip")) {
			skips = need(realloc(skips, (nskips + 1) * sizeof *skips));
			skips[nskips++] = need(strdup(a));
		} else if (!strcmp(what, "volume"))
			snprintf(volume, sizeof volume, "%s", a);
		else if (!strcmp(what, "room"))
			room = (uint32_t)strtoul(a, NULL, 10) * ((1u << 20) / BLOCK);
		else if (!strcmp(what, "tree") || !strcmp(what, "cache")) {
			if (stat(a, &st) < 0 || !S_ISDIR(st.st_mode))
				die("%s:%d: no folder %s", path, number, a);
			struct item *i = at_path(b, S_IFDIR | 0755);
			take_stat(i, &st);
			take_tree(i, a, st.st_dev, field[3] && !strcmp(field[3], "all"));
			for (i = i->child; i && *what == 'c'; i = i->next)
				if (i->host && !strncmp(i->name, "dyld_shared_cache_", 18) && !sign_cache(i) &&
				    !strstr(i->name, ".map") && !strstr(i->name, ".atlas"))
					fprintf(stderr, "hostfs: %s keeps its signature\n", i->name);
		} else if (!strcmp(what, "file")) {
			if (stat(a, &st) < 0 || !S_ISREG(st.st_mode))
				die("%s:%d: no file %s", path, number, a);
			struct item *i = at_path(b, S_IFREG | 0644);
			bool was = i->restricted || i->parent->restricted;
			take_stat(i, &st);
			i->restricted |= protect && was;
			i->uid = i->gid = 0;
			if (mode)
				i->mode = S_IFREG | mode;
			if (ours && i->size <= OWN_MAX)
				keep_contents(i, a);
			else
				i->host = need(realpath(a, NULL));
		} else if (!strcmp(what, "dir"))
			at_path(a, S_IFDIR | 0755)->mode = S_IFDIR | (mode ? mode : 0755);
		else if (!strcmp(what, "link"))
			at_path(a, S_IFLNK | 0755)->target = need(strdup(b));
		else if (!strcmp(what, "owner"))
			all_root = !strcmp(a, "root");
		else if (!strcmp(what, "protected"))
			protect = !strcmp(a, "folders");
		else if (!strcmp(what, "drop")) {
			struct item *i = at_path(a, 0);
			if (i && i != root)
				drop(i);
		} else
			die("%s:%d: %s?", path, number, what);
	}
	free(line);
	fclose(f);
	if (changed_cache) {
		static uint8_t names[] = "libnetwork\n";
		struct item *i = at_path("/usr/local/uvm/changed", S_IFREG | 0444);
		i->host = NULL;
		i->tail = names;
		i->tail_at = 0;
		i->size = sizeof names - 1;
	}
}

/* Where the disk goes: a map (contents of host files by reference) or an image. */

static struct {
	int fd;
	bool copy;
	uint64_t end;
	struct map_run *runs;
	struct map_file *files;
	size_t nruns, nfiles, cap_runs, cap_files, names_len, names_cap;
	char *names;
	uint64_t own, theirs;
} out;

static void write_at(int fd, const void *data, size_t len, uint64_t to)
{
	for (ssize_t n; len; data = (const char *)data + n, len -= (size_t)n, to += (uint64_t)n)
		if ((n = pwrite(fd, data, len, (off_t)to)) <= 0)
			die("writing: %s", strerror(errno));
}

static void add_run(uint64_t disk, uint64_t len, uint64_t where, uint32_t file)
{
	struct map_run *last = out.nruns ? &out.runs[out.nruns - 1] : NULL;
	if (last && last->file == file && last->disk + last->len == disk && last->where + last->len == where) {
		last->len += len;
		return;
	}
	if (out.nruns == out.cap_runs)
		out.runs = need(realloc(out.runs, (out.cap_runs = out.cap_runs * 2 + 1024) * sizeof *out.runs));
	out.runs[out.nruns++] = (struct map_run){disk, len, where, file, 0};
}

static void put(uint64_t disk, const void *data, size_t len)
{
	static const char zeros[BLOCK];
	const char *p = data;
	for (size_t n; len; p += n, disk += n, len -= n) {
		n = len < BLOCK ? len : BLOCK;
		if (!memcmp(p, zeros, n))
			continue;
		out.own += n;
		if (out.copy) {
			write_at(out.fd, p, n, disk);
			continue;
		}
		write_at(out.fd, p, n, out.end);
		add_run(disk, n, out.end, 0);
		out.end += n;
	}
}

static uint32_t name_file(const char *path, uint64_t size, uint64_t mtime, uint64_t inode)
{
	size_t len = strlen(path) + 1;
	if (out.nfiles == out.cap_files)
		out.files = need(realloc(out.files, (out.cap_files = out.cap_files * 2 + 1024) * sizeof *out.files));
	while (out.names_len + len > out.names_cap)
		out.names = need(realloc(out.names, out.names_cap = out.names_cap * 2 + 65536));
	memcpy(out.names + out.names_len, path, len);
	out.files[out.nfiles++] = (struct map_file){out.names_len, size, mtime, inode};
	out.names_len += len;
	return (uint32_t)out.nfiles;
}

/* With HASH, the file's own; with DISK as NOWHERE nothing is written. */
#define NOWHERE UINT64_MAX
static void copy_file(const char *path, uint64_t size, uint64_t mtime, uint64_t from, uint64_t len, uint64_t disk, uint8_t *hash)
{
	static _Thread_local char *buf;
	const size_t room = 1 << 20;
	struct stat st;
	sha sum;
	int fd = open(path, O_RDONLY);
	sha_begin(&sum);
	buf = buf ? buf : need(malloc(room));
	if (fd < 0 || fstat(fd, &st) < 0)
		die("%s: %s", path, strerror(errno));
	if ((uint64_t)st.st_size != size || MTIME_NS(st) != mtime)
		die("%s has changed", path);
	for (uint64_t at = 0; at < len;) {
		size_t n = len - at < room ? (size_t)(len - at) : room;
		if (!read_at(fd, buf, n, from + at))
			die("%s can't be read", path);
		if (disk != NOWHERE)
			write_at(out.fd, buf, n, disk + at);
		if (hash)
			sha_add(&sum, (uint8_t *)buf, n);
		at += n;
	}
	if (hash)
		sha_end(&sum, hash);
	close(fd);
}

static void put_theirs(uint64_t disk, const struct item *i, uint64_t from, uint64_t end)
{
	uint64_t len = end - from;
	if (len == 0)
		return;
	out.theirs += len;
	if (out.copy)
		copy_file(i->host, i->host_size, i->mtime, from, len, disk + from, NULL);
	else
		add_run(disk + from, len, from, name_file(i->host, i->host_size, i->mtime, i->inode));
}

static void put_file(uint64_t disk, const struct item *i)
{
	uint64_t from = i->head ? PAGE : 0, end = i->tail ? i->tail_at : i->size;
	if (i->head)
		put(disk, i->head, PAGE);
	if (i->tail)
		put(disk + i->tail_at, i->tail, i->size - i->tail_at);
	if (i->page) {
		put_theirs(disk, i, from, i->page_at);
		put(disk + i->page_at, i->page, PAGE);
		from = i->page_at + PAGE;
	}
	put_theirs(disk, i, from, end);
}

static int by_disk(const void *a, const void *b)
{
	uint64_t x = ((const struct map_run *)a)->disk, y = ((const struct map_run *)b)->disk;
	return x < y ? -1 : x > y;
}

static void finish(uint64_t disk_size)
{
	if (out.copy) {
		if (ftruncate(out.fd, (off_t)disk_size) < 0)
			die("%s", strerror(errno));
		return;
	}
	struct map_header h = {MAP_MAGIC, disk_size, out.nruns, 0, out.nfiles, 0, 0, out.names_len};
	qsort(out.runs, out.nruns, sizeof *out.runs, by_disk);
	h.runs_at = (out.end + 7) & ~7ull;
	h.files_at = h.runs_at + out.nruns * sizeof *out.runs;
	h.names_at = h.files_at + out.nfiles * sizeof *out.files;
	write_at(out.fd, out.runs, out.nruns * sizeof *out.runs, h.runs_at);
	write_at(out.fd, out.files, out.nfiles * sizeof *out.files, h.files_at);
	write_at(out.fd, out.names, out.names_len, h.names_at);
	write_at(out.fd, &h, sizeof h, 0);
}

/* HFS+ (Apple's Technical Note 1150) */

struct buf {
	uint8_t *p;
	size_t len, cap;
};

static void be(struct buf *b, uint64_t v, int bytes)
{
	if (b->len + 8 > b->cap)
		b->p = need(realloc(b->p, b->cap = b->cap * 2 + 1024));
	while (bytes--)
		b->p[b->len++] = (uint8_t)(v >> 8 * bytes);
}
#define be16(b, v) be(b, v, 2)
#define be32(b, v) be(b, v, 4)
#define be64(b, v) be(b, v, 8)

static void le(uint8_t *p, uint64_t v, int bytes)
{
	for (int i = 0; i < bytes; i++)
		p[i] = (uint8_t)(v >> 8 * i);
}

static void zeros(struct buf *b, size_t n)
{
	while (n--)
		be(b, 0, 1);
}

static uint32_t hfs_time(uint64_t ns)
{
	uint64_t s = ns / 1000000000u + HFS_EPOCH;
	return s > UINT32_MAX ? UINT32_MAX : (uint32_t)s;
}

static uint32_t blocks_of(uint64_t size)
{
	return (uint32_t)((size + BLOCK - 1) / BLOCK);
}

static uint64_t content_size(const struct item *i)
{
	return S_ISLNK(i->mode) ? strlen(i->target) : i->size;
}

static void fork_data(struct buf *b, uint64_t size, uint32_t clump, uint32_t start, uint32_t blocks)
{
	be64(b, size);
	be32(b, clump);
	be32(b, blocks);
	be32(b, blocks ? start : 0);
	be32(b, blocks);
	zeros(b, 7 * 8);
}

struct record {
	uint32_t parent;
	const char *name;
	const struct item *item;
	bool thread;
};

static struct record *records;
static size_t nrecords;

/* A letter as it is on the disk, where ':' is '/'. */
static uint16_t next_unit(const char **at)
{
	uint32_t c = next_char(at);
	return c == ':' ? '/' : (uint16_t)c;
}

static int next_lower(const char **at)
{
	uint16_t c = next_unit(at);
	return c >= 'A' && c <= 'Z' ? c + 32 : c;
}

/* The order of the kernel's FastUnicodeCompare for the letters that hfs_name lets through. */
static int by_key(const void *pa, const void *pb)
{
	const struct record *a = pa, *b = pb;
	if (a->parent != b->parent)
		return a->parent < b->parent ? -1 : 1;
	for (const char *x = a->name, *y = b->name;;) {
		int c = next_lower(&x), d = next_lower(&y);
		if (c != d)
			return c - d;
		if (!c)
			return 0;
	}
}

static size_t units(const char *name)
{
	size_t n = 0;
	for (; *name; n++)
		next_unit(&name);
	return n;
}

static void unicode(struct buf *b, const char *name)
{
	be16(b, units(name));
	while (*name)
		be16(b, next_unit(&name));
}

static void key(struct buf *b, const struct record *r)
{
	be16(b, 6 + 2 * units(r->name));
	be32(b, r->parent);
	unicode(b, r->name);
}

static void value(struct buf *b, const struct record *r)
{
	const struct item *i = r->item;
	bool dir = S_ISDIR(i->mode), sym = S_ISLNK(i->mode);
	uint32_t when = hfs_time(i->mtime);
	if (r->thread) {
		be16(b, dir ? 3 : 4);
		be16(b, 0);
		be32(b, i->parent ? i->parent->id : 1);
		unicode(b, i->name);
		return;
	}
	be16(b, dir ? 1 : 2);
	be16(b, dir ? 0 : 2);
	be32(b, dir ? i->children : 0);
	be32(b, i->id);
	for (int n = 0; n < 4; n++)
		be32(b, when);
	be32(b, 0);
	be32(b, i->uid);
	be32(b, i->gid);
	be16(b, i->restricted ? 0x0800 : 0);
	be16(b, (uint16_t)i->mode);
	be32(b, dir ? 0 : 1);
	be32(b, sym ? 0x736c6e6b : 0);
	be32(b, sym ? 0x72686170 : 0);
	be16(b, i == journal || i == journal_info ? 0x4000 : 0);        /* hidden */
	zeros(b, 6 + 16 + 4 + 4);
	if (!dir) {
		fork_data(b, content_size(i), 0, i->block, blocks_of(content_size(i)));
		zeros(b, 80);
	}
}

struct tree {
	uint8_t *nodes;
	uint32_t node_size, used, cap, depth, top, first_leaf, last_leaf, records;
};

static uint8_t *new_node(struct tree *t, int kind, int height, uint32_t back)
{
	if (t->used == t->cap) {
		t->nodes = need(realloc(t->nodes, (size_t)(t->cap = t->cap * 2 + 64) * t->node_size));
	}
	uint8_t *n = t->nodes + (size_t)t->used * t->node_size;
	memset(n, 0, t->node_size);
	n[8] = (uint8_t)kind;
	n[9] = (uint8_t)height;
	if (back) {
		uint8_t *b = t->nodes + (size_t)back * t->node_size;
		for (int i = 0; i < 4; i++) {
			b[i] = (uint8_t)(t->used >> (24 - 8 * i));
			n[4 + i] = (uint8_t)(back >> (24 - 8 * i));
		}
	}
	t->used++;
	return n;
}

static void put16(uint8_t *p, size_t v)
{
	p[0] = (uint8_t)(v >> 8);
	p[1] = (uint8_t)v;
}

/* Adds a record to the node; false if it is full. */
static bool append(uint8_t *node, uint32_t node_size, size_t *at, const struct buf *b)
{
	unsigned count = (unsigned)node[10] << 8 | node[11];
	if (*at + b->len + 2 * (count + 2) > node_size)
		return false;
	memcpy(node + *at, b->p, b->len);
	put16(node + node_size - 2 * (count + 1), *at);
	*at += b->len;
	put16(node + node_size - 2 * (count + 2), *at);
	put16(node + 10, count + 1);
	return true;
}

/* A new folder needs no more than a few of these, and the first change of the volume then doesn't have to make the catalog longer. */
#ifndef SPARE_NODES
#define SPARE_NODES 512
#endif
static uint32_t spare_nodes(void)
{
	return room ? SPARE_NODES : 0;
}

/* The first node, and those with the rest of the list of used nodes where it has no room for all of it. */
static void header_node(struct tree *t, uint32_t spare, unsigned max_key, uint32_t attributes)
{
	enum { HEADER = 106, USER = 128, GROW = 4 << 20 };
	size_t here = t->node_size - 14 - HEADER - USER - 8, each = t->node_size - 20, at = 14;
	uint32_t maps = 0, first = t->used;
	struct buf b = {0};

	while ((here + maps * each) * 8 < (size_t)t->used + maps + spare)
		maps++;
	for (uint32_t i = 0; i < maps; i++)
		new_node(t, 2, 0, i ? t->used - 1 : 0);
	uint32_t total = t->used + spare;
	uint8_t *n = t->nodes;
	if (maps)
		for (int i = 0; i < 4; i++)
			n[i] = (uint8_t)(first >> (24 - 8 * i));
	be16(&b, t->depth);
	be32(&b, t->top);
	be32(&b, t->records);
	be32(&b, t->first_leaf);
	be32(&b, t->last_leaf);
	be16(&b, t->node_size);
	be16(&b, max_key);
	be32(&b, total);
	be32(&b, total - t->used);
	be16(&b, 0);
	be32(&b, total < GROW / t->node_size ? total * t->node_size : GROW);
	be16(&b, 0);
	be32(&b, attributes);
	zeros(&b, 64);
	append(n, t->node_size, &at, &b);
	b.len = 0;
	zeros(&b, USER);
	append(n, t->node_size, &at, &b);
	for (size_t i = 0, k = 0; k <= maps; k++) {
		b.len = 0;
		for (size_t end = i + (k ? each : here); i < end; i++)
			be(&b, t->used >= 8 * (i + 1) ? 0xff : t->used > 8 * i ? 0xff00 >> (t->used - 8 * i) & 0xff : 0, 1);
		if (k)
			at = 14;
		if (!append(k ? n + (first + k - 1) * t->node_size : n, t->node_size, &at, &b))
			die("the list of used nodes doesn't fit");
	}
	free(b.p);
}

static struct tree catalog(void)
{
	struct tree t = {.node_size = NODE};
	struct buf b = {0};
	size_t at = 14, *first, *above, level, made;
	uint8_t *n;

	new_node(&t, 1, 0, 0);
	first = need(malloc((nrecords + 1) * sizeof *first));
	above = need(malloc((nrecords + 1) * sizeof *above));
	level = 0;
	n = new_node(&t, 0xff, 1, 0);
	first[level++] = 0;
	t.first_leaf = 1;
	for (size_t i = 0; i < nrecords; i++) {
		b.len = 0;
		key(&b, &records[i]);
		value(&b, &records[i]);
		if (!append(n, NODE, &at, &b)) {
			n = new_node(&t, 0xff, 1, t.used - 1);
			first[level++] = i;
			at = 14;
			append(n, NODE, &at, &b);
		}
	}
	t.last_leaf = t.used - 1;
	t.records = (uint32_t)nrecords;
	t.depth = 1;
	for (uint32_t below = 1; level > 1; level = made) {
		uint32_t start = t.used;
		made = 0;
		t.depth++;
		for (size_t i = 0; i < level; i++) {
			b.len = 0;
			key(&b, &records[first[i]]);
			be32(&b, below + (uint32_t)i);
			if (made == 0 || !append(n, NODE, &at, &b)) {
				n = new_node(&t, 0, (int)t.depth, made ? t.used - 1 : 0);
				above[made++] = first[i];
				at = 14;
				append(n, NODE, &at, &b);
			}
		}
		memcpy(first, above, made * sizeof *first);
		below = start;
	}
	t.top = t.used - 1;
	header_node(&t, spare_nodes(), 516, 6);
	free(first);
	free(above);
	free(b.p);
	return t;
}

static void collect(const struct item *i)
{
	static size_t cap;
	if (nrecords + 2 > cap)
		records = need(realloc(records, (cap = cap * 2 + 4096) * sizeof *records));
	records[nrecords++] = (struct record){i->parent ? i->parent->id : 1, i->name, i, false};
	records[nrecords++] = (struct record){i->id, "", i, true};
	for (const struct item *c = i->child; c; c = c->next)
		collect(c);
}

/* Numbers every item in the order of names, so that the same files give the same volume. */
static int by_name(const void *a, const void *b)
{
	const struct record x = {.name = (*(struct item *const *)a)->name}, y = {.name = (*(struct item *const *)b)->name};
	return by_key(&x, &y);
}

static void number(struct item *dir, uint32_t *id)
{
	size_t n = 0;
	struct item **list;
	for (struct item *i = dir->child; i; i = i->next)
		n++;
	dir->children = (uint32_t)n;
	if (n == 0)
		return;
	list = need(malloc(n * sizeof *list));
	n = 0;
	for (struct item *i = dir->child; i; i = i->next)
		list[n++] = i;
	qsort(list, n, sizeof *list, by_name);
	for (size_t i = 0; i < n; i++) {
		if (i && !by_name(&list[i - 1], &list[i]))
			die("two items named %s", list[i]->name);
		list[i]->next = i + 1 < n ? list[i + 1] : NULL;
		list[i]->id = (*id)++;
		S_ISDIR(list[i]->mode) ? nfolders++ : S_ISLNK(list[i]->mode) ? nlinks++ : nfiles++;
	}
	dir->child = list[0];
	free(list);
	for (struct item *i = dir->child; i; i = i->next)
		if (S_ISDIR(i->mode))
			number(i, id);
}

static void place(struct item *dir, uint32_t *block)
{
	for (struct item *i = dir->child; i; i = i->next) {
		if (S_ISDIR(i->mode)) {
			place(i, block);
			continue;
		}
		uint64_t end = (uint64_t)*block + blocks_of(content_size(i));
		if (end > UINT32_MAX - 16)
			die("more than 16 TB");
		i->block = *block;
		*block = (uint32_t)end;
	}
}

static void put_contents(const struct item *dir, uint64_t volume_at)
{
	for (const struct item *i = dir->child; i; i = i->next) {
		uint64_t at = volume_at + (uint64_t)i->block * BLOCK;
		if (S_ISDIR(i->mode))
			put_contents(i, volume_at);
		else if (S_ISLNK(i->mode))
			put(at, i->target, strlen(i->target));
		else if (i->size && (i->host || i->tail))
			put_file(at, i);
	}
}

/* An empty journal, with the header that the kernel gives a new one. It is in the byte order of the machine that wrote it, and all ours are little-endian. */
static void put_journal(uint64_t volume_at)
{
	struct buf info = {0};
	uint8_t head[JOURNAL_SECTOR] = {0};
	uint32_t sum = 0;

	be32(&info, 1);         /* it is in this volume */
	zeros(&info, 32);
	be64(&info, (uint64_t)journal->block * BLOCK);
	be64(&info, JOURNAL);
	put(volume_at + (uint64_t)journal_info->block * BLOCK, info.p, info.len);
	free(info.p);

	le(head, 0x4a4e4c78, 4);
	le(head + 4, 0x12345678, 4);
	le(head + 8, JOURNAL_SECTOR, 8);        /* start and end: nothing in between */
	le(head + 16, JOURNAL_SECTOR, 8);
	le(head + 24, JOURNAL, 8);
	le(head + 32, BLOCK, 4);
	le(head + 40, JOURNAL_SECTOR, 4);
	for (int i = 0; i < 44; i++)
		sum = sum << 8 ^ (sum + head[i]);
	le(head + 36, ~sum, 4);
	le(head + 44, 1, 4);
	put(volume_at + (uint64_t)journal->block * BLOCK, head, sizeof head);
}

static uint64_t mix(uint64_t h, const void *data, size_t len)
{
	for (const uint8_t *p = data; len--; p++)
		h = (h ^ *p) * 0x100000001b3u;
	return h ^ h >> 29;
}

/* Partition table */

static uint32_t crc32(const void *data, size_t len)
{
	uint32_t c = ~0u;
	for (const uint8_t *p = data; len--; p++) {
		c ^= *p;
		for (int k = 0; k < 8; k++)
			c = c >> 1 ^ (0xedb88320u & (0u - (c & 1)));
	}
	return ~c;
}

static void gpt(uint64_t disk_size, uint64_t part_size, const uint8_t disk_id[16], const uint8_t part_id[16])
{
	static const uint8_t hfs[16] = {0, 'S', 'F', 'H', 0, 0, 0xaa, 0x11, 0xaa, 0x11, 0, 0x30, 0x65, 0x43, 0xec, 0xac};
	uint8_t mbr[512] = {0}, head[512] = {0}, entries[128 * 128] = {0};
	uint64_t last = disk_size / 512 - 1;
	mbr[446 + 2] = 2;
	mbr[446 + 4] = 0xee;
	memset(mbr + 446 + 5, 0xff, 3);
	le(mbr + 446 + 8, 1, 4);
	le(mbr + 446 + 12, last > UINT32_MAX ? UINT32_MAX : last, 4);
	mbr[510] = 0x55;
	mbr[511] = 0xaa;
	memcpy(entries, hfs, 16);
	memcpy(entries + 16, part_id, 16);
	le(entries + 32, PART_START / 512, 8);
	le(entries + 40, (PART_START + part_size) / 512 - 1, 8);
	for (size_t i = 0; i < strlen(volume) && i < 35; i++)
		entries[56 + 2 * i] = (uint8_t)volume[i];
	for (int copy = 0; copy < 2; copy++) {
		memset(head, 0, sizeof head);
		memcpy(head, "EFI PART", 8);
		le(head + 8, 0x10000, 4);
		le(head + 12, 92, 4);
		le(head + 24, copy ? last : 1, 8);
		le(head + 32, copy ? 1 : last, 8);
		le(head + 40, 34, 8);
		le(head + 48, last - 33, 8);
		memcpy(head + 56, disk_id, 16);
		le(head + 72, copy ? last - 32 : 2, 8);
		le(head + 80, 128, 4);
		le(head + 84, 128, 4);
		le(head + 88, crc32(entries, sizeof entries), 4);
		le(head + 16, crc32(head, 92), 4);
		put((copy ? last : 1) * 512, head, sizeof head);
		put((copy ? last - 32 : 2) * 512, entries, sizeof entries);
	}
	put(0, mbr, sizeof mbr);
}

static void make_id(uint8_t id[16], uint64_t hash, const char *what)
{
	for (int half = 0; half < 2; half++) {
		uint64_t h = mix(mix(hash + (uint64_t)half, what, strlen(what)), volume, strlen(volume));
		memcpy(id + 8 * half, &h, 8);
	}
	id[7] = (id[7] & 0x0f) | 0x80;
	id[8] = (id[8] & 0x3f) | 0x80;
}

static uint64_t identity(void)
{
	uint64_t h = 0xcbf29ce484222325u;
	for (size_t n = 0; n < nrecords; n++) {
		const struct item *i = records[n].item;
		uint64_t facts[] = {i->id, i->mode, i->uid, i->gid, i->size, i->mtime, i->restricted};
		if (records[n].thread)
			continue;
		h = mix(mix(h, facts, sizeof facts), i->name, strlen(i->name));
		if (i->target)
			h = mix(h, i->target, strlen(i->target));
	}
	return h;
}

static void make_disk(void)
{
	uint32_t id = FIRST_ID, used = 1;
	uint64_t newest = 0, disk_size, volume_at = PART_START;
	struct buf vh = {0};
	uint8_t disk_id[16], part_id[16], *bits;

	root->name = volume;
	root->id = ROOT_ID;
	number(root, &id);
	place(root, &used);
	collect(root);
	qsort(records, nrecords, sizeof *records, by_key);
	for (size_t i = 0; i < nrecords; i++)
		newest = records[i].item->mtime > newest ? records[i].item->mtime : newest;
	uint64_t hash = identity();
	know_macos();

	struct tree cat = catalog(), ext = {.node_size = BLOCK};
	new_node(&ext, 1, 0, 0);
	header_node(&ext, 0, 10, 2);
	/* The tree of extended attributes, empty. macOS makes one, of up to 500 MB of zeros, when the volume becomes writable without it. */
	struct tree attr = {.node_size = NODE};
	uint32_t attr_nodes = room ? 16 : 0;
	if (attr_nodes) {
		new_node(&attr, 1, 0, 0);
		header_node(&attr, attr_nodes - 1, 266, 6);
	}
	uint32_t cat_at = used, cat_blocks = (cat.used + spare_nodes()) * (NODE / BLOCK);
	uint32_t attr_at = cat_at + cat_blocks, attr_blocks = attr_nodes * (NODE / BLOCK);
	uint32_t ext_at = attr_at + attr_blocks, map_at = ext_at + 1, total = map_at + 1, map_blocks;
	do
		map_blocks = (total + 8 * BLOCK - 1) / (8 * BLOCK);
	while (total != map_at + map_blocks + room + 1 && (total = map_at + map_blocks + room + 1));

	be16(&vh, 0x482b);
	be16(&vh, 4);
	/* Unmounted as it should be. Bit 31: the catalog's unused nodes are zeros, or macOS writes each when the volume becomes writable. */
	be32(&vh, 1u << 8 | (journal ? 1u << 13 : 0) | 1u << 31);
	be32(&vh, journal ? 0x4846534a : 0x31302e30);
	be32(&vh, journal ? journal_info->block : 0);
	for (int i = 0; i < 4; i++)
		be32(&vh, i == 2 ? 0 : hfs_time(newest));
	be32(&vh, nfiles + nlinks);
	be32(&vh, nfolders);
	be32(&vh, BLOCK);
	be32(&vh, total);
	be32(&vh, room);
	be32(&vh, room ? map_at + map_blocks : 0);
	be32(&vh, BLOCK);
	be32(&vh, BLOCK);
	be32(&vh, id);
	be32(&vh, 1);
	be64(&vh, 1);
	zeros(&vh, 24);
	be64(&vh, hash);
	fork_data(&vh, (uint64_t)map_blocks * BLOCK, 0, map_at, map_blocks);
	fork_data(&vh, BLOCK, 0, ext_at, 1);
	fork_data(&vh, (uint64_t)cat_blocks * BLOCK, 0, cat_at, cat_blocks);
	fork_data(&vh, (uint64_t)attr_blocks * BLOCK, attr_blocks * BLOCK, attr_at, attr_blocks);
	zeros(&vh, 80);

	put_contents(root, volume_at);
	if (journal)
		put_journal(volume_at);
	put(volume_at + (uint64_t)cat_at * BLOCK, cat.nodes, (size_t)cat.used * NODE);
	if (attr_nodes)
		put(volume_at + (uint64_t)attr_at * BLOCK, attr.nodes, NODE);
	put(volume_at + (uint64_t)ext_at * BLOCK, ext.nodes, BLOCK);
	bits = need(calloc(map_blocks, BLOCK));
	memset(bits, 0xff, total / 8);
	if (total % 8)
		bits[total / 8] = (uint8_t)(0xff00 >> total % 8);
	for (uint32_t i = map_at + map_blocks; i < total - 1; i++)
		bits[i / 8] &= (uint8_t)~(0x80 >> i % 8);
	put(volume_at + (uint64_t)map_at * BLOCK, bits, (size_t)map_blocks * BLOCK);
	put(volume_at + 1024, vh.p, vh.len);
	put(volume_at + (uint64_t)total * BLOCK - 1024, vh.p, vh.len);
	disk_size = volume_at + (uint64_t)total * BLOCK + PART_START;
	make_id(disk_id, hash, "disk");
	make_id(part_id, hash, "volume");
	gpt(disk_size, (uint64_t)total * BLOCK, disk_id, part_id);
	finish(disk_size);

	const uint8_t *p = part_id;
	printf("{\"volume\": \"%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X\", \"disk\": %llu, \"files\": %llu, "
	    "\"folders\": %llu, \"links\": %llu, \"hostBytes\": %llu, \"ownBytes\": %llu, \"changed\": [%s], \"leftOut\": {\"private\": %llu, \"names\": %llu}, \"system\": \"",
	    p[3], p[2], p[1], p[0], p[5], p[4], p[7], p[6], p[8], p[9], p[10], p[11], p[12], p[13], p[14], p[15],
	    (unsigned long long)disk_size, (unsigned long long)nfiles, (unsigned long long)nfolders, (unsigned long long)nlinks,
	    (unsigned long long)out.theirs, (unsigned long long)out.own, changed_cache ? "\"libnetwork\"" : "",
	    (unsigned long long)skipped_private,
	    (unsigned long long)skipped_names);
	for (int i = 0; i < 32; i++)
		printf("%02x", macos_id[i]);
	puts("\"}");
}

/* Reading a map again */

struct map {
	int fd;
	struct map_header h;
	struct map_run *runs;
	struct map_file *files;
	char *names;
};

static void *load(int fd, uint64_t at, uint64_t len)
{
	char *p = need(malloc(len + 1));
	if (pread(fd, p, len, (off_t)at) != (ssize_t)len)
		die("the map ends early");
	p[len] = 0;
	return p;
}

static struct map read_map(const char *path)
{
	struct map m = {.fd = open(path, O_RDONLY)};
	if (m.fd < 0 || pread(m.fd, &m.h, sizeof m.h, 0) != sizeof m.h || memcmp(m.h.magic, MAP_MAGIC, sizeof m.h.magic))
		die("%s is not a map", path);
	m.runs = load(m.fd, m.h.runs_at, m.h.nruns * sizeof *m.runs);
	m.files = load(m.fd, m.h.files_at, m.h.nfiles * sizeof *m.files);
	m.names = load(m.fd, m.h.names_at, m.h.names_len);
	return m;
}

/* One thread unless HOSTFS_COPIERS says more: with eight and the hashes alongside, a base took ten minutes on GitHub's Macs, not one.
 * Files copied whole are hashed on the way, so each is read once; those that come in parts are read again at the end. */
#define COPIERS 8
#define PIECE (16u << 20)
static struct {
	struct map m;
	uint64_t run, at, file;
	uint8_t (*hashes)[32];
	bool *hashed;
	pthread_mutex_t lock;
} todo = {.lock = PTHREAD_MUTEX_INITIALIZER};

static void *copier(void *arg)
{
	const struct map *m = &todo.m;
	for (;;) {
		pthread_mutex_lock(&todo.lock);
		if (todo.run == m->h.nruns) {
			pthread_mutex_unlock(&todo.lock);
			return arg;
		}
		const struct map_run *r = &m->runs[todo.run];
		uint64_t at = todo.at, len = r->len - at < PIECE ? r->len - at : PIECE;
		todo.at += len;
		if (todo.at == r->len)
			todo.run++, todo.at = 0;
		pthread_mutex_unlock(&todo.lock);
		if (r->file == 0) {
			char *p = load(m->fd, r->where + at, len);
			write_at(out.fd, p, len, r->disk + at);
			free(p);
		} else {
			const struct map_file *f = &m->files[r->file - 1];
			bool whole = todo.hashes && r->where + at == 0 && len == f->size;
			copy_file(m->names + f->name, f->size, f->mtime, r->where + at, len, r->disk + at, whole ? todo.hashes[r->file - 1] : NULL);
			if (whole)
				todo.hashed[r->file - 1] = true;
		}
	}
}

static void *hasher(void *arg)
{
	const struct map *m = &todo.m;
	for (;;) {
		pthread_mutex_lock(&todo.lock);
		uint64_t i = todo.file;
		while (i < m->h.nfiles && todo.hashed[i])
			i++;
		todo.file = i + 1;
		pthread_mutex_unlock(&todo.lock);
		if (i >= m->h.nfiles)
			return arg;
		copy_file(m->names + m->files[i].name, m->files[i].size, m->files[i].mtime, 0, m->files[i].size, NOWHERE, todo.hashes[i]);
	}
}

static void with_threads(void *(*work)(void *))
{
	pthread_t threads[COPIERS];
	const char *want = getenv("HOSTFS_COPIERS");
	int n = want ? atoi(want) : 1;
	n = n < 1 ? 1 : n > COPIERS ? COPIERS : n;
	for (int i = 0; i < n; i++)
		if (pthread_create(&threads[i], NULL, work, NULL))
			die("no thread to copy with");
	for (int i = 0; i < n; i++)
		pthread_join(threads[i], NULL);
}

static int by_path(const void *a, const void *b)
{
	const struct map *m = &todo.m;
	return strcmp(m->names + m->files[*(const uint32_t *)a].name, m->names + m->files[*(const uint32_t *)b].name);
}

static void copy_map(const char *path, const char *sums)
{
	todo.m = read_map(path);
	uint64_t n = todo.m.h.nfiles;
	if (sums) {
		todo.hashes = need(calloc(n + 1, sizeof *todo.hashes));
		todo.hashed = need(calloc(n + 1, sizeof *todo.hashed));
	}
	if (out.copy) {
		with_threads(copier);
		finish(todo.m.h.disk);
	}
	if (!sums)
		return;
	with_threads(hasher);
	uint32_t *order = need(malloc((n + 1) * sizeof *order));
	for (uint32_t i = 0; i < n; i++)
		order[i] = i;
	qsort(order, n, sizeof *order, by_path);
	FILE *f = fopen(sums, "w");
	if (!f)
		die("%s: %s", sums, strerror(errno));
	for (uint64_t i = 0; i < n; i++) {
		if (i && !by_path(&order[i - 1], &order[i]))
			continue;
		for (int k = 0; k < 32; k++)
			fprintf(f, "%02x", todo.hashes[order[i]][k]);
		fprintf(f, "  %s\n", todo.m.names + todo.m.files[order[i]].name);
	}
	if (fclose(f))
		die("%s: %s", sums, strerror(errno));
}

int main(int argc, char **argv)
{
	const char *what = argc > 1 ? argv[1] : "";
	bool make = argc == 4 && (!strcmp(what, "map") || !strcmp(what, "image")), copy = (argc == 4 || argc == 5) && !strcmp(what, "copy");
	if (argc == 3 && !strcmp(what, "list")) {
		struct map m = read_map(argv[2]);
		for (uint64_t i = 0; i < m.h.nfiles; i++)
			printf("%llu\t%s\n", (unsigned long long)m.files[i].size, m.names + m.files[i].name);
		return 0;
	}
	if (argc == 4 && !strcmp(what, "sums")) {
		copy_map(argv[2], argv[3]);
		return 0;
	}
	if (argc == 3 && !strcmp(what, "clean"))
		return hfs_clean(argv[2]);
	if (!make && !copy) {
		fputs("usage: hostfs map SPEC OUT.map | image SPEC OUT.img | copy IN.map OUT.img [SHA256SUMS] | sums IN.map SHA256SUMS | list IN.map | clean DISK.img\n", stderr);
		return 64;
	}
	char part[4096];
	snprintf(part, sizeof part, "%s.part", argv[3]);
	out.copy = copy || !strcmp(what, "image");
	out.end = sizeof(struct map_header);
	if ((out.fd = open(part, O_RDWR | O_CREAT | O_TRUNC, 0600)) < 0)
		die("%s: %s", part, strerror(errno));
	if (copy)
		copy_map(argv[2], argv[4]);
	else {
		root = need(calloc(1, sizeof *root));
		root->mode = S_IFDIR | 0755;
		read_spec(argv[2]);
		make_disk();
	}
	if (close(out.fd) < 0 || rename(part, argv[3]) < 0)
		die("%s: %s", argv[3], strerror(errno));
	return 0;
}

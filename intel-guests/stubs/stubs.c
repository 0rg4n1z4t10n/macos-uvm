/*
 * uvm-stubs TO FOLDER...: for each library that a library under FOLDER names, may do without and doesn't find, an empty one under TO. Apple's
 * update_dyld_shared_cache leaves a library out of its cache if one that it names is missing, also if it may be. A recovery system leaves many out.
 * empty.h is the empty library, made with room for a long name.
 * uvm-stubs -still LIBRARY COPY: a copy whose list of pointers to move is empty. The same tool gives up at a library whose pointers are scrambled on purpose.
 */
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include "empty.h"

enum { MAGIC = 0xfeedfacf, FAT = 0xcafebabe, X86_64 = 0x01000007, DYLIB = 6, LOAD_WEAK = 0x80000018, ID = 13, UUID = 27, DYLD_INFO = 0x22, REQUIRED = 0x80000000, HASWELL = 8 };

static const char *to;
static unsigned flags; // of the system's own libraries: 10.12's tool passes over a library that System Integrity Protection doesn't cover
static unsigned made, seen;

static uint32_t
le(const unsigned char *p)
{
	return (p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24);
}

static uint32_t
be(const unsigned char *p)
{
	return ((uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]);
}

static void
as_system(int fd)
{
#ifdef __APPLE__
	if (flags != 0 && fchflags(fd, flags) != 0)
		perror("uvm-stubs: flags");
#else
	(void)fd;
#endif
}

static void
end(const char *what)
{
	fprintf(stderr, "uvm-stubs: %s: %s\n", what, strerror(errno));
	exit(1);
}

static void
make(const char *name)
{
	char path[1024];
	struct stat st;
	int fd;

	if (stat(name, &st) == 0 || (strncmp(name, "/usr/lib/", 9) != 0 && strncmp(name, "/System/Library/", 16) != 0))
		return;
	if ((size_t)snprintf(path, sizeof(path), "%s%s", to, name) >= sizeof(path) || stat(path, &st) == 0)
		return;
	for (char *p = path + 1; (p = strchr(p, '/')) != NULL; *p++ = '/') {
		*p = '\0';
		if (mkdir(path, 0755) != 0 && errno != EEXIST && errno != EISDIR)
			end(path);
	}
	for (uint32_t i = 0, at = 32; i < le(empty + 16); at += le(empty + at + 4), i++)
		if (le(empty + at) == UUID) { // the tool knows a library by it, so two with the same one are one to it
			uint64_t h = 0xcbf29ce484222325;
			for (const char *c = name; *c != '\0'; c++)
				h = (h ^ (unsigned char)*c) * 0x100000001b3;
			memcpy(empty + at + 8, &h, sizeof(h));
		} else if (le(empty + at) == ID) {
			char *own = (char *)empty + at + le(empty + at + 8);
			size_t room = le(empty + at + 4) - le(empty + at + 8);
			if (strlen(name) >= room)
				return;
			memset(own, 0, room);
			strcpy(own, name);
		}
	if ((fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0755)) < 0 || write(fd, empty, empty_len) != (ssize_t)empty_len)
		end(path);
	as_system(fd);
	if (close(fd) != 0)
		end(path);
	made++;
}

static void
look(const unsigned char *d, uint64_t size)
{
	if (size < 32 || le(d) != MAGIC || le(d + 4) != X86_64 || le(d + 12) != DYLIB || 32ull + le(d + 20) > size)
		return;
	seen++;
	for (uint32_t i = 0, at = 32, stop = 32 + le(d + 20); i < le(d + 16) && at + 24 <= stop; i++) {
		uint32_t n = le(d + at + 4), name = le(d + at + 8);
		if (n < 8 || n > stop - at)
			return;
		if (le(d + at) == LOAD_WEAK && name < n && memchr(d + at + name, 0, n - name) != NULL)
			make((const char *)d + at + name);
		at += n;
	}
}

static int
each(const char *path, const struct stat *st, int kind, struct FTW *where)
{
	int fd;

	(void)where;
	if (kind != FTW_F || !S_ISREG(st->st_mode) || st->st_size < 4096 || (fd = open(path, O_RDONLY)) < 0)
		return (0);
	const unsigned char *d = mmap(NULL, (size_t)st->st_size, PROT_READ, MAP_PRIVATE, fd, 0);
	close(fd);
	if (d == MAP_FAILED)
		return (0);
	uint64_t size = (uint64_t)st->st_size, at = 0, length = size;
	if (be(d) == FAT) {
		length = 0;
		for (uint32_t i = 0, count = be(d + 4); i < count && i < 8; i++) {
			const unsigned char *a = d + 8 + 20 * i;
			if (be(a) == X86_64 && (length == 0 || (be(a + 4) & 0xff) == HASWELL) && (uint64_t)be(a + 8) + be(a + 12) <= size)
				at = be(a + 8), length = be(a + 12);
		}
	}
	look(d + at, length);
	munmap((void *)d, (size_t)st->st_size);
	return (0);
}

static void
still(unsigned char *d, uint64_t size)
{
	if (size < 32 || le(d) != MAGIC || 32ull + le(d + 20) > size)
		return;
	for (uint32_t i = 0, at = 32, stop = 32 + le(d + 20); i < le(d + 16) && at + 16 <= stop; i++) {
		uint32_t n = le(d + at + 4);
		if (n < 8 || n > stop - at)
			return;
		if ((le(d + at) & ~(uint32_t)REQUIRED) == DYLD_INFO && n >= 16)
			memset(d + at + 8, 0, 8), made++;
		at += n;
	}
}

static int
still_copy(const char *library, const char *copy)
{
	int in = open(library, O_RDONLY), out;
	struct stat st;

	if (in < 0 || fstat(in, &st) != 0 || st.st_size < 4096)
		end(library);
	unsigned char *d = mmap(NULL, (size_t)st.st_size, PROT_READ | PROT_WRITE, MAP_PRIVATE, in, 0);
	uint64_t size = (uint64_t)st.st_size;
	if (d == MAP_FAILED)
		end(library);
	if (be(d) == FAT) {
		for (uint32_t i = 0, count = be(d + 4); i < count && i < 8; i++) {
			const unsigned char *a = d + 8 + 20 * i;
			if (be(a) == X86_64 && (uint64_t)be(a + 8) + be(a + 12) <= size)
				still(d + be(a + 8), be(a + 12));
		}
	} else
		still(d, size);
	if ((out = open(copy, O_WRONLY | O_CREAT | O_EXCL, 0755)) < 0)
		end(copy);
	for (uint64_t done = 0; done < size;) {
		ssize_t n = write(out, d + done, size - done);
		if (n <= 0)
			end(copy);
		done += (uint64_t)n;
	}
	as_system(out);
	if (close(out) != 0)
		end(copy);
	printf("uvm-stubs: a still copy of %s, %u lists\n", library, made);
	return (made == 0);
}

int
main(int argc, char **argv)
{
#ifdef __APPLE__
	struct stat system;
	flags = stat("/usr/lib/dyld", &system) == 0 ? system.st_flags & SF_RESTRICTED : 0;
	printf("uvm-stubs: the system's libraries are %s\n", flags ? "protected" : "not protected");
	fflush(stdout);
#endif
	if (argc == 4 && strcmp(argv[1], "-still") == 0)
		return (still_copy(argv[2], argv[3]));
	if (argc < 3)
		return (fprintf(stderr, "uvm-stubs TO FOLDER...\n"), 2);
	to = argv[1];
	for (int i = 2; i < argc; i++)
		if (nftw(argv[i], each, 20, FTW_PHYS) != 0)
			end(argv[i]);
	printf("uvm-stubs: %u libraries, %u empty ones for those that they may do without\n", seen, made);
	return (0);
}

/*
 * uvm-stubs TO FOLDER...: for each library that a library under FOLDER names, may do without and doesn't find, an empty one under TO. Apple's
 * update_dyld_shared_cache leaves a library out of its cache if one that it names is missing, also if it may be. A recovery system leaves many out.
 * empty.h is the empty library, made with room for a long name. What others want out of a missing library stands in it with the address 0: that's what
 * a program finds for it if the library isn't there, and the tool ends at a name that it can't find.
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

enum { MAGIC = 0xfeedfacf, FAT = 0xcafebabe, X86_64 = 0x01000007, DYLIB = 6, SEGMENT = 0x19, LOAD = 12, LOAD_LAZY = 32, LOAD_WEAK = 0x80000018, ID = 13, UUID = 27, DYLD_INFO = 0x22, REQUIRED = 0x80000000, LOAD_UP = 0x80000023, REEXPORT = 0x8000001f, HASWELL = 8, LIBRARIES = 512, MISSING = 1024 };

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

static struct missing {
	char *name, **symbol;
	unsigned symbols, room;
} missing[MISSING];
static unsigned missing_count;

static struct missing *
missing_one(const char *name, int may)
{
	char path[1024];
	struct stat st;

	for (unsigned i = 0; i < missing_count; i++)
		if (strcmp(missing[i].name, name) == 0)
			return (&missing[i]);
	if (!may || missing_count == MISSING || stat(name, &st) == 0 || (strncmp(name, "/usr/lib/", 9) != 0 && strncmp(name, "/System/Library/", 16) != 0))
		return (NULL);
	if ((size_t)snprintf(path, sizeof(path), "%s%s", to, name) >= sizeof(path) || stat(path, &st) == 0)
		return (NULL);
	if ((missing[missing_count].name = strdup(name)) == NULL)
		end(name);
	return (&missing[missing_count++]);
}

static void
wants(struct missing *m, const char *symbol)
{
	if (m->symbols == m->room && (m->symbol = realloc(m->symbol, (m->room = m->room * 2 + 64) * sizeof(char *))) == NULL)
		end(m->name);
	if ((m->symbol[m->symbols++] = strdup(symbol)) == NULL)
		end(m->name);
}

static uint64_t
uleb(const unsigned char **at, const unsigned char *stop)
{
	uint64_t v = 0;
	unsigned shift = 0;

	while (*at < stop) {
		unsigned char b = *(*at)++;
		if (shift < 64)
			v |= (uint64_t)(b & 0x7f) << shift;
		shift += 7;
		if ((b & 0x80) == 0)
			break;
	}
	return (v);
}

// What a library binds, by Apple's list of steps for the loader (mach-o/loader.h).
static void
binds(const unsigned char *at, const unsigned char *stop, struct missing **library, unsigned libraries)
{
	uint64_t from = 0;

	while (at < stop) {
		unsigned char step = *at & 0xf0, small = *at & 0x0f;
		at++;
		if (step == 0x10)
			from = small;
		else if (step == 0x20)
			from = uleb(&at, stop);
		else if (step == 0x30)
			from = 0;
		else if (step == 0x40) {
			const unsigned char *zero = memchr(at, 0, (size_t)(stop - at));
			if (zero == NULL)
				return;
			if (from >= 1 && from <= libraries && library[from - 1] != NULL)
				wants(library[from - 1], (const char *)at);
			at = zero + 1;
		} else if (step == 0x60 || step == 0x70 || step == 0x80 || step == 0xa0)
			uleb(&at, stop);
		else if (step == 0xc0)
			uleb(&at, stop), uleb(&at, stop);
	}
}

static void
look(const unsigned char *d, uint64_t size)
{
	static struct missing *library[LIBRARIES];
	unsigned libraries = 0;
	const unsigned char *info = NULL;

	if (size < 32 || le(d) != MAGIC || le(d + 4) != X86_64 || le(d + 12) != DYLIB || 32ull + le(d + 20) > size)
		return;
	seen++;
	for (uint32_t i = 0, at = 32, stop = 32 + le(d + 20); i < le(d + 16) && at + 24 <= stop; i++) {
		uint32_t n = le(d + at + 4), name = le(d + at + 8), what = le(d + at);
		if (n < 8 || n > stop - at)
			return;
		if ((what == LOAD || what == LOAD_LAZY || what == LOAD_WEAK || what == LOAD_UP || what == REEXPORT) && libraries < LIBRARIES)
			library[libraries++] = name < n && memchr(d + at + name, 0, n - name) != NULL ? missing_one((const char *)d + at + name, what == LOAD_WEAK) : NULL;
		else if ((what & ~(uint32_t)REQUIRED) == DYLD_INFO && n >= 48)
			info = d + at;
		at += n;
	}
	for (int list = 16; info != NULL && list <= 32; list += 16)
		if ((uint64_t)le(info + list) + le(info + list + 4) <= size)
			binds(d + le(info + list), d + le(info + list) + le(info + list + 4), library, libraries);
}

static int
by_name(const void *a, const void *b)
{
	return (strcmp(*(char *const *)a, *(char *const *)b));
}

// The names from FIRST to LAST, which begin alike up to DONE, as a tree of the kind that the loader looks up a name in. Its numbers have five bytes each.
static uint32_t
tree(unsigned char *out, uint32_t at, char **name, unsigned first, unsigned last, size_t done)
{
	const int ends = name[first][done] == '\0';
	unsigned ways = 0;
	uint32_t next = at + 2, way;

	for (unsigned i = first + (unsigned)ends, k; i < last; i = k, ways++) {
		size_t same = strlen(name[i]);
		for (k = i + 1; k < last && name[k][done] == name[i][done]; k++) {
			size_t n = done;
			while (n < same && name[k][n] == name[i][n])
				n++;
			same = n;
		}
		next += (uint32_t)(same - done) + 1 + 5;
	}
	if (ends)
		next += 2;
	out[at++] = ends ? 2 : 0;
	if (ends)
		out[at++] = 2, out[at++] = 0; // an address of its own, not one in the library: 0
	out[at++] = (unsigned char)ways;
	way = at;
	for (unsigned i = first + (unsigned)ends, k; i < last; i = k) {
		size_t same = strlen(name[i]);
		for (k = i + 1; k < last && name[k][done] == name[i][done]; k++) {
			size_t n = done;
			while (n < same && name[k][n] == name[i][n])
				n++;
			same = n;
		}
		memcpy(out + way, name[i] + done, same - done);
		way += (uint32_t)(same - done);
		out[way++] = 0;
		for (int b = 0; b < 5; b++)
			out[way++] = (unsigned char)((next >> (7 * b) & 0x7f) | (b < 4 ? 0x80 : 0));
		next = tree(out, next, name, i, k, same);
	}
	return (next);
}

static void
put(unsigned char *at, uint32_t v)
{
	for (int i = 0; i < 4; i++)
		at[i] = (unsigned char)(v >> (8 * i));
}

static void
make(struct missing *m)
{
	char path[1024];
	int fd;
	unsigned distinct = 0;
	size_t room = 64;

	snprintf(path, sizeof(path), "%s%s", to, m->name);
	for (char *p = path + 1; (p = strchr(p, '/')) != NULL; *p++ = '/') {
		*p = '\0';
		if (mkdir(path, 0755) != 0 && errno != EEXIST && errno != EISDIR)
			end(path);
	}
	if (m->symbols != 0)
		qsort(m->symbol, m->symbols, sizeof(char *), by_name);
	for (unsigned i = 0; i < m->symbols; i++)
		if (distinct == 0 || strcmp(m->symbol[distinct - 1], m->symbol[i]) != 0)
			m->symbol[distinct++] = m->symbol[i], room += strlen(m->symbol[i]) + 32;
	const uint32_t begins = (empty_len + 7) & ~7u;
	unsigned char *all = calloc(1, begins + room);
	if (all == NULL)
		end(path);
	memcpy(all, empty, empty_len);
	const uint32_t names = distinct ? (tree(all + begins, 0, m->symbol, 0, distinct, 0) + 7) & ~7u : 0, size = distinct ? begins + names : empty_len;
	for (uint32_t i = 0, at = 32; i < le(all + 16); at += le(all + at + 4), i++) {
		const uint32_t what = le(all + at);
		if (what == UUID) { // the tool knows a library by it, so two with the same one are one to it
			uint64_t h = 0xcbf29ce484222325;
			for (const char *c = m->name; *c != '\0'; c++)
				h = (h ^ (unsigned char)*c) * 0x100000001b3;
			memcpy(all + at + 8, &h, sizeof(h));
		} else if (what == ID) {
			char *own = (char *)all + at + le(all + at + 8);
			size_t space = le(all + at + 4) - le(all + at + 8);
			if (strlen(m->name) >= space)
				return;
			memset(own, 0, space);
			strcpy(own, m->name);
		} else if ((what & ~(uint32_t)REQUIRED) == DYLD_INFO && distinct)
			put(all + at + 40, begins), put(all + at + 44, names);
		else if (what == SEGMENT && strcmp((const char *)all + at + 8, "__LINKEDIT") == 0) {
			put(all + at + 48, size - le(all + at + 40));
			put(all + at + 32, (size - le(all + at + 40) + 4095) & ~4095u);
		}
	}
	if ((fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0755)) < 0 || write(fd, all, size) != (ssize_t)size)
		end(path);
	as_system(fd);
	if (close(fd) != 0)
		end(path);
	free(all);
	made++;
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
	for (unsigned i = 0; i < missing_count; i++)
		make(&missing[i]);
	printf("uvm-stubs: %u libraries, %u empty ones for those that they may do without\n", seen, made);
	return (0);
}

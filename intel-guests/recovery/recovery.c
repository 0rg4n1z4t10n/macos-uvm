/*
 * recovery DMG FOLDER: makes what uvm-vmm's direct start takes out of Apple's BaseSystem.dmg of macOS 10.9 to 10.15, without mounting it:
 * disk.img (the whole disk, as it is), boot.kc (its kernel with drivers, unpacked), kernel (the same without them, as Apple's kextcache wants one) and
 * boot-uuid (its volume's UUID, as boot.efi hands it over).
 * recovery kernel FILE OUT: only unpacks a kernel, such as one that kextcache made; recovery plain FILE OUT: also takes the drivers off.
 * recovery programs DISK: the paths of all files in it that may be run or are named .dylib.
 * recovery disk FILE OUT: only the disk, also out of the package that Apple's full installers have around InstallESD.dmg.
 * recovery cut FILE FROM SIZE OUT: SIZE bytes of the disk from FROM on, for which FILE needs only its end and the bytes that recovery where FILE FROM SIZE names, "FIRST LAST".
 * recovery file DISK PATH OUT: one file of such a disk.
 * recovery system DISK FOLDER: all but the disk, from one that is unpacked already.
 */
#include <bzlib.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>
#ifdef __APPLE__
#include <compression.h>
#elif defined(UVM_LZFSE)
#include <lzfse.h>
#define compression_decode_buffer(out, size, in, n, work, kind) lzfse_decode_buffer(out, size, in, n, work)
#endif

#define SECTOR 512
typedef uint8_t u8;

static _Noreturn void
end(const char *how, ...)
{
	va_list v;

	va_start(v, how);
	fprintf(stderr, "recovery: ");
	vfprintf(stderr, how, v);
	fputc('\n', stderr);
	exit(1);
}

static uint64_t
be(const u8 *p, int n)
{
	uint64_t v = 0;

	while (n--)
		v = v << 8 | *p++;
	return v;
}

static void *
get(size_t n)
{
	void *p = calloc(1, n ? n : 1);

	if (p == NULL)
		end("no memory for %zu bytes", n);
	return p;
}

/* The disk image */

static size_t
unbase64(const char *s, const char *stop, u8 *out)
{
	size_t n = 0;
	uint32_t bits = 0;
	int have = 0;

	for (; s < stop; s++) {
		int v = *s >= 'A' && *s <= 'Z' ? *s - 'A' : *s >= 'a' && *s <= 'z' ? *s - 'a' + 26 : *s >= '0' && *s <= '9' ? *s - '0' + 52 :
		    *s == '+' ? 62 : *s == '/' ? 63 : -1;
		if (v < 0)
			continue;
		bits = bits << 6 | (uint32_t)v;
		if ((have += 6) >= 8)
			out[n++] = (u8)(bits >> (have -= 8));
	}
	return n;
}

static void
unpack_chunk(uint32_t type, const u8 *in, size_t n, u8 *out, size_t size)
{
	z_stream z = { .next_in = (u8 *)(uintptr_t)in, .avail_in = (uInt)n, .next_out = out, .avail_out = (uInt)size };
	unsigned made = (unsigned)size;

	switch (type) {
	case 1:
		if (n != size)
			end("a plain chunk of the wrong size");
		memcpy(out, in, n);
		return;
	case 0x80000005:
		if (inflateInit(&z) != Z_OK || inflate(&z, Z_FINISH) != Z_STREAM_END || z.total_out != size)
			end("a damaged zlib chunk");
		inflateEnd(&z);
		return;
	case 0x80000006:
		if (BZ2_bzBuffToBuffDecompress((char *)out, &made, (char *)(uintptr_t)in, (unsigned)n, 0, 0) != BZ_OK || made != size)
			end("a damaged bzip2 chunk");
		return;
#if defined(__APPLE__) || defined(UVM_LZFSE)
	case 0x80000007:
		if (compression_decode_buffer(out, size, in, n, NULL, COMPRESSION_LZFSE) != size)
			end("a damaged LZFSE chunk");
		return;
#endif
	default:
		end("a chunk packed in a way that this program doesn't know: %#x", type);
	}
}

/* Only these bytes of a disk are wanted; first and last are then the bytes of the file that hold them. */
struct part { uint64_t from, size, first, last; bool look; };

static uint64_t
write_disk(const u8 *dmg, size_t length, int to, struct part *part)
{
	const u8 *koly = dmg + length - SECTOR, *data, *xml;
	const char *at, *stop;
	uint64_t sectors, base;

	if (length < SECTOR || memcmp(koly, "koly", 4) != 0)
		end("not a disk image of Apple's");
	if (be(koly + 0xd8, 8) + be(koly + 0xe0, 8) > length)
		end("a disk image that isn't whole");
	data = dmg + be(koly + 0x18, 8);
	sectors = be(koly + 0x1ec, 8);
	xml = dmg + be(koly + 0xd8, 8);
	stop = (const char *)xml + be(koly + 0xe0, 8);
	if ((part == NULL || !part->look) && ftruncate(to, (off_t)(part != NULL ? part->size : sectors * SECTOR)) != 0)
		end("the disk: %s", strerror(errno));
	if ((at = memmem(xml, (size_t)(stop - (const char *)xml), "<key>blkx</key>", 15)) == NULL)
		end("a disk image without a table");
	if ((stop = memmem(at, (size_t)(stop - at), "</array>", 8)) == NULL)
		end("a table without an end");
	while ((at = memmem(at, (size_t)(stop - at), "<data>", 6)) != NULL) {
		const char *over = memmem(at, (size_t)(stop - at), "</data>", 7);
		if (over == NULL)
			break;
		u8 *table = get((size_t)(over - at));
		size_t n = unbase64(at + 6, over, table);
		if (n < 204 || memcmp(table, "mish", 4) != 0 || 204 + be(table + 200, 4) * 40 > n)
			end("a table that isn't whole");
		base = be(table + 8, 8);
		for (uint64_t i = 0, count = be(table + 200, 4); i < count; i++) {
			const u8 *c = table + 204 + i * 40;
			uint32_t type = (uint32_t)be(c, 4);
			uint64_t sector = base + be(c + 8, 8), size = be(c + 16, 8) * SECTOR, from = be(c + 24, 8), packed = be(c + 32, 8);
			if (type == 0xffffffff)
				break;
			if (type == 0 || type == 2 || type == 0x7ffffffe || size == 0)
				continue;
			if (size > 1u << 30 || from + packed > length || sector * SECTOR + size > sectors * SECTOR)
				end("a chunk outside of the disk");
			uint64_t begin = 0, stop_at = size, start = sector * SECTOR;
			if (part != NULL) {
				if (start + size <= part->from || start >= part->from + part->size)
					continue;
				begin = start < part->from ? part->from - start : 0;
				stop_at = start + size > part->from + part->size ? part->from + part->size - start : size;
				start -= part->from;
				from += (uint64_t)(data - dmg);
				part->first = part->last == 0 || from < part->first ? from : part->first;
				part->last = from + packed > part->last ? from + packed : part->last;
				from -= (uint64_t)(data - dmg);
				if (part->look)
					continue;
			}
			u8 *out = get(size);
			unpack_chunk(type, data + from, packed, out, size);
			for (uint64_t done = begin; done < stop_at;) {
				ssize_t w = pwrite(to, out + done, stop_at - done, (off_t)(start + done));
				if (w <= 0)
					end("writing the disk: %s", strerror(errno));
				done += (uint64_t)w;
			}
			free(out);
		}
		free(table);
		at = over;
	}
	return sectors * SECTOR;
}

/* A package of Apple's (xar): moves *AT and *LENGTH to the first disk image in it. */
static void
open_package(const u8 **at, size_t *length)
{
	const u8 *file = *at;
	uint64_t head = be(file + 4, 2), packed = be(file + 8, 8), offset, n;
	uLongf size = (uLongf)be(file + 16, 8);
	char *list, *name, *data, *stop;

	if (head + packed > *length || size > 1u << 26)
		end("a package that isn't whole");
	list = get(size + 1);
	if (uncompress((u8 *)list, &size, file + head, (uLong)packed) != Z_OK || (name = strstr(list, ".dmg</name>")) == NULL)
		end("a package without a disk image");
	*name = '\0';
	for (data = NULL, stop = list; (stop = strstr(stop, "<file ")) != NULL; stop++)
		data = stop;
	if (data == NULL || (stop = strstr(data, "<offset>")) == NULL || (name = strstr(data, "<length>")) == NULL)
		end("a package that names no place for its disk image");
	offset = head + packed + strtoull(stop + 8, NULL, 10), n = strtoull(name + 8, NULL, 10);
	if (offset > *length || n > *length - offset)
		end("a package that isn't whole");
	*at += offset, *length = (size_t)n;
	free(list);
}

/* The volume, HFS+ */

struct volume {
	const u8 *at;
	size_t size;
	uint32_t block;
	u8 *catalog, *extents;
	size_t catalog_size, extents_size;
};

static void
add_extents(const struct volume *v, const u8 *list, u8 *out, uint64_t size, uint64_t *done, uint32_t *blocks)
{
	for (int i = 0; i < 8 && *done < size; i++) {
		uint64_t start = be(list + 8 * i, 4) * v->block, n = be(list + 8 * i + 4, 4) * v->block;
		*blocks += (uint32_t)be(list + 8 * i + 4, 4);
		if (n == 0)
			return;
		if (n > size - *done)
			n = size - *done;
		if (start + n > v->size)
			end("a file outside of the volume");
		memcpy(out + *done, v->at + start, n);
		*done += n;
	}
}

/* Calls EACH with every record of a B-tree until it returns true. */
static bool
records(const u8 *tree, size_t size, bool (*each)(const u8 *key, const u8 *data, void *arg), void *arg)
{
	uint32_t node_size, node;

	if (size < 512)
		return false;
	node_size = (uint32_t)be(tree + 14 + 18, 2);
	for (node = (uint32_t)be(tree + 14 + 10, 4); node != 0; node = (uint32_t)be(tree + (size_t)node * node_size, 4)) {
		if (node_size < 512 || ((size_t)node + 1) * node_size > size)
			end("a damaged catalogue");
		const u8 *n = tree + (size_t)node * node_size;
		for (uint32_t i = 0, count = (uint32_t)be(n + 10, 2); i < count; i++) {
			uint32_t at = (uint32_t)be(n + node_size - 2 * (i + 1), 2);
			if (at + 8 > node_size)
				end("a damaged catalogue");
			uint32_t key = (uint32_t)be(n + at, 2);
			if (at + 2 + key + (key & 1) + 2 > node_size)
				end("a damaged catalogue");
			if (each(n + at, n + at + 2 + key + (key & 1), arg))
				return true;
		}
	}
	return false;
}

struct more { uint32_t file, block; const u8 *found; };

static bool
more_extents(const u8 *key, const u8 *data, void *arg)
{
	struct more *m = arg;

	if (key[2] != 0 || be(key + 4, 4) != m->file || be(key + 8, 4) != m->block)
		return false;
	m->found = data;
	return true;
}

static u8 *
read_fork(const struct volume *v, const u8 *fork, uint32_t file, uint64_t *size)
{
	uint64_t done = 0;
	uint32_t blocks = 0;
	u8 *out;

	*size = be(fork, 8);
	if (*size > v->size)
		end("a file larger than its volume");
	out = get(*size);
	add_extents(v, fork + 16, out, *size, &done, &blocks);
	while (done < *size) {
		struct more m = { file, blocks, NULL };
		if (!records(v->extents, v->extents_size, more_extents, &m))
			end("a file with a part that isn't there");
		add_extents(v, m.found, out, *size, &done, &blocks);
	}
	return out;
}

struct look { uint32_t parent;	/* 0: in any folder */
	 const char *name; size_t length; const u8 *found; };

static bool
by_name(const u8 *key, const u8 *data, void *arg)
{
	struct look *l = arg;

	if ((l->parent != 0 && be(key + 2, 4) != l->parent) || be(key + 6, 2) != l->length || (data[1] != 1 && data[1] != 2))
		return false;
	for (size_t i = 0; i < l->length; i++)
		if (key[8 + 2 * i] != 0 || key[9 + 2 * i] != (u8)l->name[i])
			return false;
	l->found = data;
	return true;
}

static u8 *
read_file(const struct volume *v, const char *path, uint64_t *size)
{
	uint32_t folder = 2;

	for (;;) {
		size_t n = strcspn(path, "/");
		struct look l = { folder, path, n, NULL };
		if (!records(v->catalog, v->catalog_size, by_name, &l))
			return NULL;
		if (path[n] == '\0' && l.found[1] == 2) {
			if (memcmp(l.found + 48, "hlnkhfs+", 8) == 0) {	/* a second name: the file itself is in a folder of its own */
				char node[24];
				l = (struct look){ 0, node, (size_t)snprintf(node, sizeof(node), "iNode%u", (unsigned)be(l.found + 44, 4)), NULL };
				if (!records(v->catalog, v->catalog_size, by_name, &l) || l.found[1] != 2)
					return NULL;
			}
			return read_fork(v, l.found + 88, (uint32_t)be(l.found + 8, 4), size);
		}
		if (path[n] == '\0' || l.found[1] != 1)
			return NULL;
		folder = (uint32_t)be(l.found + 8, 4);
		path += n + 1;
	}
}

/* Every folder's name, or, once they are known, the path of every file that is a program or a library by its rights or its name */
struct paths { char **names; uint32_t *parent, most; bool files; };

static bool
each_path(const u8 *key, const u8 *data, void *arg)
{
	struct paths *p = arg;
	uint32_t folder = (uint32_t)be(key + 2, 4), id = (uint32_t)be(data + 8, 4);
	size_t length = be(key + 6, 2);
	char name[256] = "", *parts[64];
	int n = 0;

	if (data[1] != (p->files ? 2 : 1) || length > 255 || 6 + 2 * length > be(key, 2))
		return false;
	for (size_t i = 0; i < length; i++) {
		if (key[8 + 2 * i] != 0 || key[9 + 2 * i] < ' ' || key[9 + 2 * i] > '~')
			return false;
		name[i] = (char)key[9 + 2 * i];
	}
	if (!p->files) {
		if (id < p->most && p->names[id] == NULL && (p->names[id] = strdup(name)) != NULL)
			p->parent[id] = folder;
		return false;
	}
	if (be(data + 42, 2) >> 12 == 012 || memcmp(data + 48, "slnk", 4) == 0)
		return false;
	if ((be(data + 42, 2) & 0111) == 0 && memcmp(data + 48, "hlnk", 4) != 0 && (length < 6 || strcmp(name + length - 6, ".dylib") != 0))
		return false;
	for (; folder != 2; folder = p->parent[folder]) {
		if (folder >= p->most || p->names[folder] == NULL || n == 64)
			return false;
		parts[n++] = p->names[folder];
	}
	while (n-- > 0)
		printf("/%s", parts[n]);
	printf("/%s\n", name);
	return false;
}

static void
print_programs(const struct volume *v, uint32_t most)
{
	struct paths p = { get(most * sizeof(*p.names)), get(most * sizeof(*p.parent)), most, false };

	records(v->catalog, v->catalog_size, each_path, &p);
	p.files = true;
	records(v->catalog, v->catalog_size, each_path, &p);
}

static bool
is_volume(const u8 *disk, uint64_t size, uint64_t at)
{
	return at + 1536 <= size && (memcmp(disk + at + 1024, "H+", 2) == 0 || memcmp(disk + at + 1024, "HX", 2) == 0);
}

static uint64_t
le(const u8 *p, int n)
{
	uint64_t v = 0;

	while (n--)
		v = v << 8 | p[n];
	return v;
}

static uint64_t
find_volume(const u8 *disk, uint64_t size)
{
	if (is_volume(disk, size, 0))
		return 0;
	if (size > 34 * SECTOR && memcmp(disk + SECTOR, "EFI PART", 8) == 0) {
		uint64_t table = le(disk + SECTOR + 72, 8) * SECTOR, count = le(disk + SECTOR + 80, 4), each = le(disk + SECTOR + 84, 4);
		for (uint64_t i = 0; i < count && table + (i + 1) * each <= size; i++)
			if (is_volume(disk, size, le(disk + table + i * each + 32, 8) * SECTOR))
				return le(disk + table + i * each + 32, 8) * SECTOR;
	}
	if (size > SECTOR && disk[510] == 0x55 && disk[511] == 0xaa)
		for (const u8 *entry = disk + 446; entry < disk + 510; entry += 16)
			if (entry[4] == 0xaf && is_volume(disk, size, le(entry + 8, 4) * SECTOR))
				return le(entry + 8, 4) * SECTOR;
	/* Apple's partition map counts in the blocks that sector 0 names, 2048 bytes in 10.9's and 10.10's recovery. */
	uint64_t block = size >= 4 && memcmp(disk, "ER", 2) == 0 && be(disk + 2, 2) >= SECTOR ? be(disk + 2, 2) : SECTOR;
	if (size >= 2 * block && memcmp(disk + block, "PM", 2) == 0)
		for (uint64_t i = 1, count = be(disk + block + 4, 4); i <= count && (i + 1) * block <= size; i++)
			if (is_volume(disk, size, be(disk + i * block + 8, 4) * block))
				return be(disk + i * block + 8, 4) * block;
	end("no HFS+ volume in it");
}

/* The kernel */

static size_t
lzss(const u8 *in, size_t n, u8 *out, size_t size)
{
	u8 window[4096];
	unsigned at = 4096 - 18, flags = 0;
	size_t o = 0, i = 0;

	memset(window, ' ', sizeof(window));
	while (o < size && i < n) {
		if (!((flags >>= 1) & 0x100))
			flags = in[i++] | 0xff00;
		if (flags & 1) {
			if (i == n)
				break;
			out[o++] = window[at] = in[i++];
			at = (at + 1) & 4095;
		} else {
			if (i + 2 > n)
				break;
			unsigned start = in[i] | (in[i + 1] & 0xf0) << 4, length = (in[i + 1] & 15) + 3;
			i += 2;
			for (unsigned k = 0; k < length && o < size; k++) {
				out[o++] = window[at] = window[(start + k) & 4095];
				at = (at + 1) & 4095;
			}
		}
	}
	return o;
}

static size_t
lzvn(const u8 *in, size_t n, u8 *out, size_t size)
{
	size_t o = 0, i = 0, distance = 0;

	while (o < size && i + 3 < n) {
		unsigned op = in[i], low = op & 7;
		size_t literal, match;
		if (op >= 0xe0) {
			size_t count = op & 15 ? op & 15 : in[i + 1] + 16u;
			i += op & 15 ? 1 : 2;
			literal = op & 0x10 ? 0 : count;
			match = op & 0x10 ? count : 0;
		} else if (op >= 0xa0 && op < 0xc0) {
			unsigned more = in[i + 1] | in[i + 2] << 8;
			literal = op >> 3 & 3, match = (low << 2 | (more & 3)) + 3, distance = more >> 2, i += 3;
		} else if ((op >= 0x70 && op < 0x80) || op >= 0xd0 || (low == 6 && op < 0x40)) {
			if (op == 14 || op == 22) {
				i++;
				continue;
			}
			break;
		} else {
			literal = op >> 6, match = (op >> 3 & 7) + 3;
			if (low == 7)
				distance = in[i + 1] | (size_t)in[i + 2] << 8, i += 3;
			else if (low == 6)
				i++;
			else
				distance = (size_t)low << 8 | in[i + 1], i += 2;
		}
		if (literal > n - i || literal + match > size - o)
			break;
		memcpy(out + o, in + i, literal);
		o += literal, i += literal;
		if (match != 0 && (distance == 0 || distance > o))
			break;
		for (; match != 0; match--, o++)
			out[o] = out[o - distance];
	}
	return o;
}

static u8 *
unpack_kernel(u8 *in, uint64_t *size)
{
	uint64_t n = *size, made;
	u8 *out;

	if (n > 0x200 && be(in, 4) == 0xcafebabe)
		for (uint64_t i = 0, count = be(in + 4, 4); i < count && i < 8; i++)
			if (be(in + 8 + 20 * i, 4) == 0x01000007) {
				uint64_t at = be(in + 16 + 20 * i, 4), length = be(in + 20 + 20 * i, 4);
				if (at + length > n)
					end("a kernel that isn't whole");
				in += at, n = length;
				break;
			}
	if (n > 0x180 && memcmp(in, "comp", 4) == 0) {
		uint64_t packed = be(in + 16, 4);
		*size = be(in + 12, 4);
		if (packed > n - 0x180)
			end("a kernel that isn't whole");
		out = get(*size);
		made = memcmp(in + 4, "lzss", 4) == 0 ? lzss(in + 0x180, packed, out, *size) : memcmp(in + 4, "lzvn", 4) == 0 ? lzvn(in + 0x180, n - 0x180, out, *size) : 0;
		if (made != *size || adler32(1, out, (uInt)made) != be(in + 8, 4))
			end("a kernel that comes out wrong (%.4s, %llu of %llu bytes)", in + 4, (unsigned long long)made, (unsigned long long)*size);
		in = out, n = made;
	}
	if (n < 32 || le(in, 4) != 0xfeedfacf || le(in + 4, 4) != 0x01000007)
		end("not an Intel kernel: %llu bytes, %08llx", (unsigned long long)n, n < 4 ? 0 : (unsigned long long)be(in, 4));
	*size = n;
	return in;
}

/* The kernel before kextcache put drivers behind it: their segments are empty and the file ends where the others do. */
static u8 *
without_drivers(const u8 *in, uint64_t *size)
{
	uint64_t at = 32, end_of = 32 + le(in + 20, 4), length = 0, where = 0;
	u8 *out = NULL;

	if (end_of > *size)
		end("a kernel that isn't whole");
	for (int turn = 0; turn < 2; turn++) {
		if (turn == 1) {
			out = get(length);
			memcpy(out, in, length);
		}
		for (at = 32; at + 72 <= end_of; at += le(in + at + 4, 4)) {
			const u8 *c = in + at;
			uint64_t n = le(c + 4, 4);
			if (n < 8 || n > end_of - at)
				end("a kernel with broken load commands");
			if (le(c, 4) != 0x19)
				continue;
			if (strncmp((const char *)c + 8, "__PRELINK_", 10) != 0) {
				uint64_t to = le(c + 40, 8) + le(c + 48, 8);
				if (to > *size)
					end("a kernel that isn't whole");
				if (turn == 0 && to > length)
					length = to;
				if (strncmp((const char *)c + 8, "__LINKEDIT", 16) == 0)
					where = at;
				continue;
			}
			if (turn == 0 || where == 0)
				continue;
			memcpy(out + at + 24, in + where + 24, 8);
			memset(out + at + 32, 0, 8);
			memcpy(out + at + 40, in + where + 40, 8);
			memset(out + at + 48, 0, 8);
			for (uint64_t i = 0, section = at + 72; i < le(c + 64, 4) && section + 80 <= at + n; i++, section += 80) {
				memcpy(out + section + 32, in + where + 24, 8);
				memset(out + section + 40, 0, 8);
				memcpy(out + section + 48, in + where + 40, 4);
			}
		}
	}
	*size = length;
	return out;
}

static void
keep(const char *name, const void *data, size_t n)
{
	int fd = open(name, O_WRONLY | O_CREAT | O_TRUNC, 0644);

	for (size_t done = 0; fd >= 0 && done < n;) {
		ssize_t w = write(fd, (const u8 *)data + done, n - done < 1u << 30 ? n - done : 1u << 30);
		if (w <= 0)
			end("%s: %s", name, strerror(errno));
		done += (size_t)w;
	}
	if (fd < 0 || close(fd) != 0)
		end("%s: %s", name, strerror(errno));
}

/* RFC 1321, for 16 + 8 bytes: Apple makes a volume's UUID with it. */
static void
md5_24(const u8 in[24], u8 out[16])
{
	static const u8 turns[4][4] = { { 7, 12, 17, 22 }, { 5, 9, 14, 20 }, { 4, 11, 16, 23 }, { 6, 10, 15, 21 } };
	uint32_t s[4] = { 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476 }, k[64], w[16] = { 0 };
	uint32_t a = s[0], b = s[1], c = s[2], d = s[3];

	for (int i = 0; i < 64; i++)
		k[i] = (uint32_t)(fabs(sin(i + 1)) * 4294967296.0);
	for (int i = 0; i < 6; i++)
		w[i] = (uint32_t)le(in + 4 * i, 4);
	w[6] = 0x80, w[14] = 24 * 8;
	for (int i = 0; i < 64; i++) {
		uint32_t f = i < 16 ? (b & c) | (~b & d) : i < 32 ? (d & b) | (~d & c) : i < 48 ? b ^ c ^ d : c ^ (b | ~d);
		int g = i < 16 ? i : i < 32 ? (5 * i + 1) & 15 : i < 48 ? (3 * i + 5) & 15 : (7 * i) & 15, r = turns[i / 16][i % 4];
		uint32_t x = a + f + k[i] + w[g];
		a = d, d = c, c = b, b += x << r | x >> (32 - r);
	}
	s[0] += a, s[1] += b, s[2] += c, s[3] += d;
	memcpy(out, s, 16);
}

/* Returns its header. */
static const u8 *
open_volume(struct volume *v, const u8 *disk, uint64_t size)
{
	uint64_t start = find_volume(disk, size), length;
	const u8 *header = disk + start + 1024;

	v->at = disk + start, v->size = size - start, v->block = (uint32_t)be(header + 40, 4);
	v->extents = read_fork(v, header + 192, 3, &length), v->extents_size = length;
	v->catalog = read_fork(v, header + 272, 4, &length), v->catalog_size = length;
	return header;
}

int
main(int argc, char **argv)
{
	static const char *const kernels[] = {
		"System/Library/PrelinkedKernels/prelinkedkernel", "System/Library/Caches/com.apple.kext.caches/Startup/kernelcache",
	};
	struct stat st;
	struct volume v = { 0 };
	uint64_t size, n = 0;
	u8 *kernel = NULL, *text, uuid[16], name[24] = { 0xb3, 0xe2, 0x0f, 0x39, 0xf2, 0x92, 0x11, 0xd6, 0x97, 0xa4, 0x00, 0x30, 0x65, 0x43, 0xec, 0xac };
	char id[40], *at;
	int in, out = -1;

	const bool plain = argc == 4 && strcmp(argv[1], "plain") == 0, only = plain || (argc == 4 && strcmp(argv[1], "kernel") == 0);
	const bool programs = argc == 3 && strcmp(argv[1], "programs") == 0;
	const bool whole = argc == 4 && strcmp(argv[1], "disk") == 0, there = argc == 4 && strcmp(argv[1], "system") == 0;
	if (argc == 5 && strcmp(argv[1], "file") == 0) {
		if ((in = open(argv[2], O_RDONLY)) < 0 || fstat(in, &st) != 0 || st.st_size < SECTOR)
			end("%s: %s", argv[2], strerror(errno));
		const u8 *image = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, in, 0);
		if (image == MAP_FAILED)
			end("%s: %s", argv[2], strerror(errno));
		open_volume(&v, image, (uint64_t)st.st_size);
		if ((text = read_file(&v, argv[3], &n)) == NULL)
			end("no %s in it", argv[3]);
		keep(argv[4], text, n);
		return 0;
	}
	if ((argc == 6 && strcmp(argv[1], "cut") == 0) || (argc == 5 && strcmp(argv[1], "where") == 0)) {
		struct part part = { strtoull(argv[3], NULL, 10), strtoull(argv[4], NULL, 10), 0, 0, argc == 5 };
		if ((in = open(argv[2], O_RDONLY)) < 0 || fstat(in, &st) != 0 || st.st_size < SECTOR || (!part.look && (out = open(argv[5], O_RDWR | O_CREAT | O_TRUNC, 0644)) < 0))
			end("%s: %s", argv[2], strerror(errno));
		const u8 *image = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, in, 0);
		if (image == MAP_FAILED)
			end("%s: %s", argv[2], strerror(errno));
		write_disk(image, (size_t)st.st_size, part.look ? -1 : out, &part);
		if (part.look)
			printf("%llu %llu\n", (unsigned long long)part.first, (unsigned long long)part.last - 1);
		return 0;
	}
	if (argc == 3 && strcmp(argv[1], "image") == 0) {
		if ((in = open(argv[2], O_RDONLY)) < 0 || fstat(in, &st) != 0 || st.st_size < SECTOR)
			end("%s: %s", argv[2], strerror(errno));
		const u8 *file = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, in, 0), *image = file;
		size_t length = (size_t)st.st_size;
		if (file == MAP_FAILED || memcmp(file, "xar!", 4) != 0)
			end("%s: not a package", argv[2]);
		open_package(&image, &length);
		printf("%llu %zu\n", (unsigned long long)(image - file), length);
		return 0;
	}
	if (argc != 3 && !only && !whole && !there)
		end("recovery DMG FOLDER, recovery kernel, plain or disk FILE OUT, recovery cut FILE FROM SIZE OUT, recovery where FILE FROM SIZE, recovery system DISK FOLDER, recovery file DISK PATH OUT, recovery image PACKAGE, or recovery programs DISK");
	argv += only || programs || whole || there;
	if ((in = open(argv[1], O_RDONLY)) < 0 || fstat(in, &st) != 0 || st.st_size < SECTOR)
		end("%s: %s", argv[1], strerror(errno));
	u8 *dmg = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, in, 0);
	if (dmg != MAP_FAILED && programs) {
		print_programs(&v, (uint32_t)be(open_volume(&v, dmg, (size_t)st.st_size) + 64, 4));
		return 0;
	}
	if (dmg != MAP_FAILED && only) {
		n = (uint64_t)st.st_size;
		kernel = unpack_kernel(dmg, &n);
		if (plain)
			kernel = without_drivers(kernel, &n);
		keep(argv[2], kernel, n);
		return 0;
	}
	if (dmg != MAP_FAILED && whole) {
		const u8 *image = dmg;
		size_t length = (size_t)st.st_size;
		if (memcmp(image, "xar!", 4) == 0)
			open_package(&image, &length);
		if ((out = open(argv[2], O_RDWR | O_CREAT | O_TRUNC, 0644)) < 0)
			end("%s: %s", argv[2], strerror(errno));
		printf("disk %llu MB\n", (unsigned long long)write_disk(image, length, out, NULL) >> 20);
		return 0;
	}
	if (dmg == MAP_FAILED || (mkdir(argv[2], 0755) != 0 && errno != EEXIST) || chdir(argv[2]) != 0)
		end("%s: %s", argv[2], strerror(errno));
	const u8 *disk = dmg;
	size = (uint64_t)st.st_size;
	if (!there) {
		if ((out = open("disk.img", O_RDWR | O_CREAT | O_TRUNC, 0644)) < 0)
			end("disk.img: %s", strerror(errno));
		size = write_disk(dmg, (size_t)st.st_size, out, NULL);
		if ((disk = mmap(NULL, size, PROT_READ, MAP_SHARED, out, 0)) == MAP_FAILED)
			end("disk.img: %s", strerror(errno));
	}

	const u8 *header = open_volume(&v, disk, size);
	uint64_t length;
	for (size_t i = 0; (kernel == NULL || n == 0) && i < sizeof(kernels) / sizeof(*kernels); i++)
		kernel = read_file(&v, kernels[i], &n);
	if (kernel == NULL)
		end("no kernel in it");
	kernel = unpack_kernel(kernel, &n);
	keep("boot.kc", kernel, n);
	kernel = without_drivers(kernel, &n);
	keep("kernel", kernel, n);

	memcpy(name + 16, header + 80 + 24, 8);
	md5_24(name, uuid);
	uuid[6] = (uuid[6] & 0x0f) | 0x30, uuid[8] = (uuid[8] & 0x3f) | 0x80;
	for (int i = 0, o = 0; i < 16; i++)
		o += snprintf(id + o, sizeof(id) - (size_t)o, "%s%02X", i == 4 || i == 6 || i == 8 || i == 10 ? "-" : "", uuid[i]);
	keep("boot-uuid", id, strlen(id));

	printf("disk %llu MB, volume at %llu, kernel %llu MB\n", (unsigned long long)size >> 20, (unsigned long long)(v.at - disk), (unsigned long long)n >> 20);
	if ((text = read_file(&v, "System/Library/CoreServices/SystemVersion.plist", &length)) != NULL && length != 0 &&
	    (at = memmem(text, length, "<key>ProductBuildVersion</key>", 30)) != NULL && (at = memmem(at, (size_t)((char *)text + length - at), "<string>", 8)) != NULL)
		printf("build %.*s\n", (int)strcspn(at + 8, "<"), at + 8);
	return 0;
}

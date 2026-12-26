/* hostfs clean DISK.img: takes what was deleted out of a disk with an HFS+ volume, in place and without mounting it, so that
 * a layer that goes to others holds only the files one can see in it. Zeros are written over:
 *   - the volume's free blocks, and what lies behind the end of a file in its last block;
 *   - in the catalog and the other two trees, unused nodes and the unused part of used ones, where old names stay;
 *   - the journal's old transactions.
 * The volume has to be unmounted cleanly (or remounted read-only). Exit 3 means that it wasn't, or that it is built in a way
 * this program doesn't know, and that nothing was changed; the caller then takes the way through a mounted copy. */
#define _GNU_SOURCE
#define _DARWIN_C_SOURCE
#define _FILE_OFFSET_BITS 64
#include "hostfs.h"

#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { REFUSED = 3, DATA = 0, RESOURCE = 0xff };

struct extent { uint32_t start, count; };
struct fork { uint64_t size; struct extent *list; size_t n; uint32_t blocks; };
struct piece { uint32_t file, from; uint8_t kind; struct extent e[8]; };
struct range { uint64_t at, len; };

static int fd;
static uint64_t volume;
static uint32_t block_size, total_blocks;
static struct piece *pieces;
static size_t npieces;
static struct range *ranges;      /* to be zeroed, once everything has been looked at */
static size_t nranges;
static uint64_t cleaned;

static void refuse(const char *why)
{
	fprintf(stderr, "hostfs clean: %s\n", why);
	exit(REFUSED);
}

static void *get(size_t n)
{
	void *p = calloc(1, n ? n : 1);
	if (!p)
		refuse("out of memory");
	return p;
}

static uint32_t b16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
static uint32_t b32(const uint8_t *p) { return b16(p) << 16 | b16(p + 2); }
static uint64_t b64(const uint8_t *p) { return (uint64_t)b32(p) << 32 | b32(p + 4); }

static void read_disk(void *to, size_t len, uint64_t at)
{
	for (ssize_t n; len; to = (char *)to + n, len -= (size_t)n, at += (uint64_t)n)
		if ((n = pread(fd, to, len, (off_t)at)) <= 0)
			refuse("the disk ends too early");
}

static void later(uint64_t at, uint64_t len)
{
	static size_t cap;
	if (!len)
		return;
	if (nranges == cap && !(ranges = realloc(ranges, (cap = cap * 2 + 1024) * sizeof *ranges)))
		refuse("out of memory");
	ranges[nranges++] = (struct range){at, len};
}

static uint64_t place(uint32_t block)
{
	return volume + (uint64_t)block * block_size;
}

/* The fork whose description is at P; more than eight extents are in the tree for that. */
static struct fork fork_at(const uint8_t *p, uint32_t file, uint8_t kind)
{
	struct fork f = {.size = b64(p), .blocks = b32(p + 12)};
	uint32_t have = 0;
	f.list = get((8 + npieces * 8) * sizeof *f.list);
	for (int i = 0; i < 8 && have < f.blocks; i++, have += f.list[f.n++].count)
		f.list[f.n] = (struct extent){b32(p + 16 + 8 * i), b32(p + 20 + 8 * i)};
	for (bool more = true; more && have < f.blocks;) {
		more = false;
		for (size_t i = 0; i < npieces; i++)
			if (pieces[i].file == file && pieces[i].kind == kind && pieces[i].from == have) {
				for (int k = 0; k < 8 && have < f.blocks; k++, have += f.list[f.n++].count)
					f.list[f.n] = pieces[i].e[k];
				more = true;
				break;
			}
	}
	if (have != f.blocks || f.size > (uint64_t)f.blocks * block_size)
		refuse("a file's blocks don't add up");
	for (size_t i = 0; i < f.n; i++)
		if ((uint64_t)f.list[i].start + f.list[i].count > total_blocks)
			refuse("a file's blocks are outside the volume");
	return f;
}

/* Where on the disk the LEN bytes of the fork from AT on are, in runs. */
static void each_run(const struct fork *f, uint64_t at, uint64_t len, void (*what)(uint64_t disk, uint64_t len, void *), void *arg)
{
	uint64_t from = 0;
	for (size_t i = 0; i < f->n && len; i++) {
		uint64_t size = (uint64_t)f->list[i].count * block_size;
		if (at < from + size) {
			uint64_t n = from + size - at < len ? from + size - at : len;
			what(place(f->list[i].start) + at - from, n, arg);
			at += n;
			len -= n;
		}
		from += size;
	}
}

static void read_run(uint64_t disk, uint64_t len, void *arg)
{
	uint8_t **to = arg;
	read_disk(*to, len, disk);
	*to += len;
}

static void zero_run(uint64_t disk, uint64_t len, void *arg)
{
	(void)arg;
	later(disk, len);
}

static uint8_t *contents(const struct fork *f)
{
	uint8_t *p = get(f->size), *to = p;
	each_run(f, 0, f->size, read_run, &to);
	return p;
}

/* The end of the last block, and blocks beyond it. */
static void tail(const struct fork *f)
{
	each_run(f, f->size, (uint64_t)f->blocks * block_size - f->size, zero_run, NULL);
}

struct tree { struct fork f; uint8_t *p; uint32_t node, nodes; };

static const uint8_t *record(const struct tree *t, uint32_t node, uint32_t i, size_t *len)
{
	const uint8_t *n = t->p + (size_t)node * t->node;
	uint32_t count = b16(n + 10);
	if (i > count || 2 * (count + 1) + 14 > t->node)
		refuse("a tree's node is damaged");
	uint32_t at = b16(n + t->node - 2 * (i + 1)), end = i < count ? b16(n + t->node - 2 * (i + 2)) : at;
	if (at < 14 || end < at || end > t->node - 2 * (count + 1))
		refuse("a tree's node is damaged");
	*len = end - at;
	return n + at;
}

static struct tree tree_at(const uint8_t *p, uint32_t file)
{
	struct tree t = {.f = fork_at(p, file, DATA)};
	if (!t.f.size)
		return t;
	t.p = contents(&t.f);
	if (t.f.size < 512)
		refuse("a tree is too short");
	t.node = b16(t.p + 32);
	t.nodes = b32(t.p + 36);
	if (t.node < 512 || t.node & (t.node - 1) || (uint64_t)t.nodes * t.node > t.f.size)
		refuse("a tree has nodes of an unknown size");
	return t;
}

static void each_leaf(const struct tree *t, void (*what)(const uint8_t *key, const uint8_t *value, size_t len))
{
	if (!t->p)
		return;
	uint32_t seen = 0;
	for (uint32_t node = b32(t->p + 24); node; node = b32(t->p + (size_t)node * t->node)) {
		if (node >= t->nodes || seen++ > t->nodes || t->p[(size_t)node * t->node + 8] != 0xff)
			refuse("a tree's leaves are damaged");
		for (uint32_t i = 0, n = b16(t->p + (size_t)node * t->node + 10); i < n; i++) {
			size_t len;
			const uint8_t *key = record(t, node, i, &len);
			size_t used = len < 2 ? len : 2 + b16(key);
			used += used & 1;
			if (used >= len)
				refuse("a tree's record is damaged");
			what(key, key + used, len - used);
		}
	}
}

/* Unused nodes, and what is between a used node's records and the list of their places. */
static void tidy(const struct tree *t)
{
	if (!t->p)
		return;
	uint32_t node = 0, i = 0;
	for (uint32_t map = 0; node < t->nodes; map = b32(t->p + (size_t)map * t->node)) {
		size_t len;
		if (node && (!map || map >= t->nodes || t->p[(size_t)map * t->node + 8] != 2))
			refuse("a tree's list of used nodes is damaged");
		const uint8_t *bits = record(t, map, node ? 0 : 2, &len);
		if (!len)
			refuse("a tree's list of used nodes is empty");
		for (i = 0; i < len * 8 && node < t->nodes; i++, node++) {
			const uint8_t *n = t->p + (size_t)node * t->node;
			uint64_t at = (uint64_t)node * t->node, size = t->node;
			if (bits[i / 8] & 0x80 >> i % 8) {
				uint32_t count = b16(n + 10);
				size_t none;
				at = (uint64_t)(record(t, node, count, &none) - t->p);
				size = (uint64_t)(node + 1) * t->node - 2 * (count + 1) - at;
			}
			for (uint64_t k = 0; k < size; k++)
				if (t->p[at + k]) {
					each_run(&t->f, at, size, zero_run, NULL);
					break;
				}
		}
	}
	each_run(&t->f, (uint64_t)t->nodes * t->node, t->f.size - (uint64_t)t->nodes * t->node, zero_run, NULL);
	tail(&t->f);
}

static void take_piece(const uint8_t *key, const uint8_t *value, size_t len)
{
	static size_t cap;
	if (b16(key) != 10 || len < 64)
		refuse("the tree of extents is damaged");
	if (npieces == cap && !(pieces = realloc(pieces, (cap = cap * 2 + 64) * sizeof *pieces)))
		refuse("out of memory");
	struct piece *p = &pieces[npieces++];
	*p = (struct piece){.file = b32(key + 4), .from = b32(key + 8), .kind = key[2]};
	for (int i = 0; i < 8; i++)
		p->e[i] = (struct extent){b32(value + 8 * i), b32(value + 8 * i + 4)};
}

/* Files deleted while they were open wait in one of these two folders, as tempNUMBER, for the next mount. */
static bool named(const uint8_t *key, const char *name, size_t len, bool whole)
{
	size_t have = b16(key + 6);
	if (whole ? have != len : have < len)
		return false;
	for (size_t i = 0; i < len; i++)
		if (b16(key + 8 + 2 * i) != (uint8_t)name[i])
			return false;
	return true;
}

static void look_at_file(const uint8_t *key, const uint8_t *value, size_t len)
{
	static const char files[] = "\0\0\0\0HFS+ Private Data", folders[] = ".HFS+ Private Directory Data\r";
	static uint32_t private[2];
	uint32_t parent = b32(key + 2), kind = b16(value);
	if (kind != 1 && kind != 2)
		return;
	if (len < (kind == 1 ? 88u : 248u) || 8 + 2 * b16(key + 6) > 2 + b16(key))
		refuse("the catalog is damaged");
	if (parent && (parent == private[0] || parent == private[1]) && named(key, "temp", 4, false))
		refuse("a file that was deleted while open is still there");
	if (kind == 1) {
		if (parent == 2 && named(key, files, sizeof files - 1, true))
			private[0] = b32(value + 8);
		if (parent == 2 && named(key, folders, sizeof folders - 1, true))
			private[1] = b32(value + 8);
		return;
	}
	struct fork data = fork_at(value + 88, b32(value + 8), DATA), resource = fork_at(value + 168, b32(value + 8), RESOURCE);
	tail(&data);
	tail(&resource);
	free(data.list);
	free(resource.list);
}

static void look_at_attribute(const uint8_t *key, const uint8_t *value, size_t len)
{
	if (b32(value) != 0x20)
		return;
	if (len < 88)
		refuse("the tree of attributes is damaged");
	if (b32(value + 8 + 12)) {
		struct fork f = fork_at(value + 8, b32(key + 4), 1);
		tail(&f);
		free(f.list);
	}
}

static void look_at_journal(uint32_t info_block)
{
	uint8_t info[52], h[48];
	read_disk(info, sizeof info, place(info_block));
	uint32_t flags = b32(info);
	uint64_t at = b64(info + 36), size = b64(info + 44), start, end;
	uint32_t magic, header;
	if (flags & 4)
		return;
	if (!(flags & 1) || at + size > (uint64_t)total_blocks * block_size)
		refuse("the journal is elsewhere");
	read_disk(h, sizeof h, volume + at);
	memcpy(&magic, h, 4);
	memcpy(&start, h + 8, 8);
	memcpy(&end, h + 16, 8);
	memcpy(&header, h + 40, 4);
	if (magic != 0x4a4e4c78 || header < sizeof h || header > size)
		refuse("the journal is of an unknown kind");
	if (start != end)
		refuse("the journal isn't empty");
	later(volume + at + header, size - header);
}

static uint64_t find_volume(void)
{
	static const uint8_t hfs[16] = {0, 0x53, 0x46, 0x48, 0, 0, 0xaa, 0x11, 0xaa, 0x11, 0, 0x30, 0x65, 0x43, 0xec, 0xac};
	uint8_t h[92], e[128];
	uint64_t entries, first;
	uint32_t count, size;
	read_disk(h, sizeof h, 512);
	if (memcmp(h, "EFI PART", 8))
		return 0;
	memcpy(&entries, h + 72, 8);
	memcpy(&count, h + 80, 4);
	memcpy(&size, h + 84, 4);
	for (uint32_t i = 0; i < count && i < 1024; i++) {
		read_disk(e, sizeof e, entries * 512 + (uint64_t)i * size);
		if (!memcmp(e, hfs, sizeof hfs)) {
			memcpy(&first, e + 32, 8);
			return first * 512;
		}
	}
	refuse("no HFS+ volume");
	return 0;
}

static void zero(uint64_t at, uint64_t len)
{
	static uint8_t buf[1 << 20];
	const uint64_t end = at + len;
	while (at < end) {
		size_t n = end - at < sizeof buf ? (size_t)(end - at) : sizeof buf, k = 0;
#ifdef SEEK_DATA
		off_t data = lseek(fd, (off_t)at, SEEK_DATA);
		if (data < 0 && errno == ENXIO)
			return;
		if (data > (off_t)at) {
			at = (uint64_t)data < end ? (uint64_t)data : end;
			continue;
		}
#endif
		read_disk(buf, n, at);
		while (k < n && !buf[k])
			k++;
		if (k < n) {
			memset(buf, 0, n);
			for (size_t done = 0; done < n;) {
				ssize_t w = pwrite(fd, buf + done, n - done, (off_t)(at + done));
				if (w <= 0) {
					fprintf(stderr, "hostfs clean: writing: %s\n", strerror(errno));
					exit(1);
				}
				done += (size_t)w;
			}
			cleaned += n - k;
		}
		at += n;
	}
}

int hfs_clean(const char *path)
{
	uint8_t vh[512];
	if ((fd = open(path, O_RDWR)) < 0) {
		fprintf(stderr, "hostfs clean: %s: %s\n", path, strerror(errno));
		return 1;
	}
	volume = find_volume();
	read_disk(vh, sizeof vh, volume + 1024);
	uint32_t attributes = b32(vh + 4);
	if (memcmp(vh, "H+", 2) && memcmp(vh, "HX", 2))
		refuse("no HFS+ volume");
	if (!(attributes & 1u << 8) || attributes & 1u << 11)
		refuse("the volume wasn't unmounted cleanly");
	block_size = b32(vh + 40);
	total_blocks = b32(vh + 44);
	if (block_size < 512 || block_size & (block_size - 1))
		refuse("unknown size of blocks");
	if (attributes & 1u << 13)
		look_at_journal(b32(vh + 12));

	struct tree extents = tree_at(vh + 192, 3);
	each_leaf(&extents, take_piece);
	struct tree files = tree_at(vh + 272, 4), attrs = tree_at(vh + 352, 8);
	each_leaf(&files, look_at_file);
	each_leaf(&attrs, look_at_attribute);
	tidy(&extents);
	tidy(&files);
	tidy(&attrs);

	struct fork map = fork_at(vh + 112, 6, DATA);
	if (map.size < ((uint64_t)total_blocks + 7) / 8)
		refuse("the list of free blocks is too short");
	uint8_t *bits = contents(&map);
	uint32_t from = 0, unused = 0;
	for (uint32_t i = 0; i <= total_blocks; i++) {
		bool used = i == total_blocks || bits[i / 8] & 0x80 >> i % 8;
		unused += !used;
		if (used) {
			later(place(from), (uint64_t)(i - from) * block_size);
			from = i + 1;
		}
	}
	if (unused != b32(vh + 48))
		refuse("the count of free blocks is another");
	for (size_t i = 0; i < nranges; i++)
		zero(ranges[i].at, ranges[i].len);
	if (fsync(fd) < 0 || close(fd) < 0) {
		fprintf(stderr, "hostfs clean: %s\n", strerror(errno));
		return 1;
	}
	printf("{\"free\": %llu, \"zeroed\": %llu}\n", (unsigned long long)unused * block_size, (unsigned long long)cleaned);
	return 0;
}

/*
 * payload PACKAGE LIST [PATTERN...] > FILE: the files that Apple's installer would take out of PACKAGE, as the cpio archive (odc) that is in it, without
 * those whose name fits a PATTERN of fnmatch(3), in which * takes a / too. LIST gets a line for each file that is kept: its size and its name.
 *
 * PACKAGE is a xar archive: a head, a list in XML packed with zlib, and the files. Its file Payload is "pbzx", the size of a piece, and then pieces
 * with a flag word (bit 24: another one follows) and a length, each an xz file of its own, or plain when packing didn't help.
 */
#include <fnmatch.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#ifdef __APPLE__
size_t compression_decode_buffer(uint8_t *, size_t, const uint8_t *, size_t, void *, int);	/* <compression.h> */
#define COMPRESSION_LZMA 0x306
#else
#include <lzma.h>
#endif

#define HEAD 76

static char **patterns;
static FILE *list;

static void
stop(const char *why)
{
	fprintf(stderr, "payload: %s\n", why);
	exit(1);
}

static uint64_t
big(const uint8_t *p, int n)
{
	uint64_t v = 0;

	while (n-- > 0)
		v = v << 8 | *p++;
	return (v);
}

static uint8_t *
bytes(FILE *f, size_t n)
{
	uint8_t *p = malloc(n + 1);

	if (p == NULL || fread(p, 1, n, f) != n)
		stop("the package ends too early");
	p[n] = 0;
	return (p);
}

/* The bytes of the archive come here in order, in pieces of any size. */
static void
archive(const uint8_t *p, size_t n)
{
	static uint8_t head[HEAD + 1], *name;
	static size_t had;
	static uint64_t left, pad;
	static int keep, over;

	while (n > 0 && !over) {
		size_t part;

		if (left > 0) {
			part = n < left ? n : (size_t)left;
			if (keep && fwrite(p, 1, part, stdout) != part)
				stop("cannot write");
			left -= part;
			p += part;
			n -= part;
			continue;
		}
		if (had < HEAD) {
			part = n < HEAD - had ? n : HEAD - had;
			memcpy(head + had, p, part);
			had += part;
			p += part;
			n -= part;
			if (had < HEAD)
				return;
			if (memcmp(head, "070707", 6) != 0)
				stop("not the kind of archive that is known here");
			char size[7] = "";
			memcpy(size, head + 59, 6);
			pad = strtoul(size, NULL, 8);
			if (pad == 0 || (name = malloc(pad)) == NULL)
				stop("a file without a name");
		}
		part = HEAD + pad - had;
		if (part > n)
			part = n;
		memcpy(name + had - HEAD, p, part);
		had += part;
		p += part;
		n -= part;
		if (had < HEAD + pad)
			return;
		name[pad - 1] = 0;
		left = strtoull((char *)head + 65, NULL, 8);
		over = strcmp((char *)name, "TRAILER!!!") == 0;
		keep = 1;
		for (char **t = patterns; *t != NULL && !over; t++)
			keep &= fnmatch(*t, (char *)name, 0) != 0;
		if (keep) {
			fwrite(head, 1, HEAD, stdout);
			fwrite(name, 1, pad, stdout);
			if (!over)
				fprintf(list, "%llu %s\n", (unsigned long long)left, name);
		}
		free(name);
		had = 0;
	}
}

static void
piece(uint8_t *p, size_t n, uint8_t *out, size_t room)
{
	size_t made = 0;

	if (n < 6 || memcmp(p, "\3757zXZ", 6) != 0) {
		archive(p, n);
		return;
	}
#ifdef __APPLE__
	made = compression_decode_buffer(out, room, p, n, NULL, COMPRESSION_LZMA);
#else
	uint64_t memory = UINT64_MAX;
	size_t at = 0;
	if (lzma_stream_buffer_decode(&memory, 0, NULL, p, &at, n, out, &made, room) != LZMA_OK)
		made = 0;
#endif
	if (made == 0)
		stop("a piece cannot be unpacked");
	archive(out, made);
}

int
main(int argc, char **argv)
{
	FILE *f = argc >= 3 ? fopen(argv[1], "rb") : NULL;

	if (f == NULL || (list = fopen(argv[2], "w")) == NULL) {
		fprintf(stderr, "payload PACKAGE LIST [PATTERN...] > FILE\n");
		return (2);
	}
	patterns = argv + 3;

	uint8_t *head = bytes(f, 28);
	uint64_t skip = big(head + 4, 2), packed = big(head + 8, 8), plain = big(head + 16, 8);
	if (memcmp(head, "xar!", 4) != 0 || skip < 28 || packed > 64 << 20 || plain > 256 << 20)
		stop("not a package");
	fseeko(f, (off_t)skip, SEEK_SET);
	uint8_t *xml = bytes(f, packed), *text = calloc(1, plain + 1);
	uLongf got = plain;
	if (text == NULL || uncompress(text, &got, xml, packed) != Z_OK)
		stop("its list cannot be unpacked");

	char *at = NULL, *end, *name = strstr((char *)text, "<name>Payload</name>");
	if (name != NULL)
		for (at = name; at > (char *)text && strncmp(at, "<file ", 6) != 0; at--)
			;
	end = at != NULL ? strstr(at, "</file>") : NULL;
	char *data = at != NULL ? strstr(at, "<data>") : NULL, *offset = data != NULL ? strstr(data, "<offset>") : NULL;
	if (end == NULL || offset == NULL || offset > end)
		stop("no Payload in it");
	fseeko(f, (off_t)(skip + packed + strtoull(offset + 8, NULL, 10)), SEEK_SET);

	uint8_t *p = bytes(f, 12);
	uint64_t room = big(p + 4, 8), more = 1 << 24;
	if (memcmp(p, "pbzx", 4) != 0 || room > 256 << 20)
		stop("a Payload of another kind");
	uint8_t *out = malloc(room);
	while (more & 1 << 24) {
		uint8_t *h = bytes(f, 16);
		uint64_t n = big(h + 8, 8);

		more = big(h, 8);
		if (n > room + 4096)
			stop("a piece that is too long");
		uint8_t *q = bytes(f, n);
		piece(q, n, out, room);
		free(q);
		free(h);
	}
	return (fflush(stdout) != 0 || fclose(list) != 0);
}

/* kc_leave_out on a made-up collection: three kexts of which one goes, two sharing a page of data. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/firmware/kcprep.h>
#include "check.h"

#define BASE 0xffffff8000000000ull
#define HEADER 0x10000u
#define LINK 0x40000u
#define SIZE 0x50000u

static uint8_t mem[SIZE];

static void
put32(uint64_t at, uint32_t v)
{
	memcpy(mem + at, &v, 4);
}

static void
put64(uint64_t at, uint64_t v)
{
	memcpy(mem + at, &v, 8);
}

static uint32_t
get32(uint64_t at)
{
	uint32_t v;
	memcpy(&v, mem + at, 4);
	return v;
}

static void
header(uint64_t at, uint32_t type)
{
	put32(at, 0xfeedfacf), put32(at + 12, type), put32(at + 16, 0), put32(at + 20, 0);
}

static uint64_t
command(uint64_t head, uint32_t cmd, uint32_t size)
{
	uint64_t at = head + 32 + get32(head + 20);
	put32(at, cmd), put32(at + 4, size);
	put32(head + 16, get32(head + 16) + 1), put32(head + 20, get32(head + 20) + size);
	return at;
}

static void
segment(uint64_t head, const char *name, uint64_t at, uint64_t size)
{
	uint64_t c = command(head, 0x19, 72);
	strcpy((char *)mem + c + 8, name);
	put64(c + 24, BASE + at), put64(c + 32, size), put64(c + 40, at), put64(c + 48, size);
}

static void
entry(const char *name, uint64_t at)
{
	uint64_t c = command(HEADER, 0x80000035u, 48);
	put64(c + 8, BASE + at), put64(c + 16, at), put32(c + 24, 32);
	strncpy((char *)mem + c + 32, name, 16);
}

static void
collection(void)
{
	static const char *const names[] = {"kernel", "a", "b", "c"};

	memset(mem, 0, sizeof(mem));
	header(HEADER, 12);
	segment(HEADER, "__TEXT", HEADER, 0x10000);
	segment(HEADER, "__DATA", 0x20000, 0x10000);
	segment(HEADER, "__LINKEDIT", LINK, 0x1000);
	for (uint32_t i = 0; i < 4; i++) {
		uint64_t at = HEADER + 0x1000 * (i + 1);
		header(at, 11);
		segment(at, "__TEXT", at, 0x1000);
		segment(at, "__LINKEDIT", LINK, 0x1000);
		entry(names[i], at);
	}
	/* a has pages 1 to 3 of the data, b has 3 (from its middle) and 4, c 5. */
	segment(HEADER + 0x1000, "__DATA", 0x20000, 0x1000);
	segment(HEADER + 0x2000, "__DATA", 0x21000, 0x2800);
	segment(HEADER + 0x3000, "__DATA", 0x23800, 0x1800);
	segment(HEADER + 0x4000, "__DATA", 0x25000, 0x1000);
	uint64_t f = command(HEADER, 0x80000034u, 16);
	put32(f + 8, LINK), put32(f + 12, 0x200);
	put32(LINK + 4, 0x20);
	put32(LINK + 0x20, 3), put32(LINK + 0x28, 0x10);
	put32(LINK + 0x30, 34), mem[LINK + 0x35] = 0x10, mem[LINK + 0x36] = 11, put64(LINK + 0x38, 0x10000), mem[LINK + 0x44] = 6;
	for (uint32_t p = 0; p < 6; p++) {
		mem[LINK + 0x46 + 2 * p] = 8;
		put64(0x20008 + 0x1000 * p, 0x20000 + p);
	}
}

static int
gone(void *ctx, const char *bundle, size_t len)
{
	return len == strlen(ctx) && memcmp(ctx, bundle, len) == 0;
}

static int
starts(uint32_t p)
{
	return mem[LINK + 0x46 + 2 * p] == 8 && mem[LINK + 0x47 + 2 * p] == 0;
}

int
main(void)
{
	const char *why = "";

	collection();
	CHECK(kc_leave_out(mem, SIZE, HEADER, LINK, LINK, 0x1000, gone, "a", &why) == 1);
	CHECK(starts(0) && !starts(1) && !starts(2) && starts(3) && starts(4) && starts(5));
	CHECK(get32(HEADER + 16) == 7);
	uint32_t left = get32(HEADER + 20), fixups = 0, entries = 0;
	uint64_t c = HEADER + 32;
	for (uint32_t i = 0; i < 7; i++) {
		CHECK(get32(c + 4) >= 16 && get32(c + 4) <= left);
		if (get32(c) == 0x80000035u) {
			CHECK(strcmp((char *)mem + c + 32, "a") != 0);
			entries++;
		}
		fixups += get32(c) == 0x80000034u;
		left -= get32(c + 4), c += get32(c + 4);
	}
	CHECK(left == 0 && fixups == 1 && entries == 3 && get32(c) == 0);

	collection();
	uint8_t *before = malloc(SIZE);
	memcpy(before, mem, SIZE);
	CHECK(kc_leave_out(mem, SIZE, HEADER, LINK, LINK, 0x1000, gone, "x", &why) == 0);
	CHECK(memcmp(before, mem, SIZE) == 0);
	CHECK(kc_leave_out(mem, SIZE, HEADER, LINK, LINK, 0x30, gone, "a", &why) == -1 && *why != 0);
	CHECK(memcmp(before, mem, SIZE) == 0);
	put64(0x21008, 1ull << 63);
	memcpy(before, mem, SIZE);
	CHECK(kc_leave_out(mem, SIZE, HEADER, LINK, LINK, 0x1000, gone, "a", &why) == -1);
	CHECK(memcmp(before, mem, SIZE) == 0);
	free(before);

	/* The same after kc_drop_linkedit, which has applied the fixups itself: only the entry goes. */
	collection();
	uint8_t *file = malloc(SIZE);
	memcpy(file, mem, SIZE);
	CHECK(kc_drop_linkedit(mem, SIZE, file, SIZE, HEADER, &why) == 0);
	CHECK(kc_leave_out(mem, SIZE, HEADER, 0, 0, 0, gone, "a", &why) == 1);
	CHECK(get32(HEADER + 16) == 7 && get32(0x21008) == (uint32_t)(BASE + HEADER + 0x20001));
	free(file);
	return 0;
}

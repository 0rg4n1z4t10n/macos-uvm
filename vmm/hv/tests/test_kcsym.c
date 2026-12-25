/* kc_symbol_range against the plain search, on symbol tables made at random. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/firmware/kcsym.h>
#include "check.h"

#define NAMES 700
#define SIZE 0x20000u
#define SYMS 0x1000u
#define STRINGS 0x10000u

struct nlist { uint32_t strx; uint8_t type, sect; uint16_t desc; uint64_t value; };

static bool
plain(const uint8_t *kc, uint32_t count, uint32_t strings, const char *name, uint64_t *start, uint64_t *end)
{
	const struct nlist *s = (const struct nlist *)(kc + SYMS);
	int found = 0;

	*end = ~0ull;
	for (uint32_t i = 0; i < count; i++)
		if ((s[i].type & 0xee) == 0xe && s[i].strx < strings && strcmp((const char *)kc + STRINGS + s[i].strx, name) == 0) {
			*start = s[i].value;
			found++;
		}
	for (uint32_t i = 0; i < count; i++)
		if ((s[i].type & 0xee) == 0xe && s[i].value > *start && s[i].value < *end)
			*end = s[i].value;
	return found == 1 && *end != ~0ull;
}

int
main(void)
{
	int hits = 0;

	for (unsigned round = 0; round < 60; round++) {
		uint8_t *kc = calloc(1, SIZE);
		uint32_t *mh = (uint32_t *)kc, count = round * 40, used = 1;
		struct nlist *s = (struct nlist *)(kc + SYMS);

		CHECK(kc != NULL);
		srand(round);
		mh[4] = 2;
		mh[8] = 0x19, mh[9] = 72;
		mh[26] = 2, mh[27] = 24, mh[28] = SYMS, mh[29] = count, mh[30] = STRINGS;
		uint32_t at[NAMES];
		for (int i = 0; i < NAMES; i++) {
			at[i] = used;
			used += (uint32_t)sprintf((char *)kc + STRINGS + used, "_name%d%s", i % 650, i % 7 ? "" : "_long") + 1;
		}
		mh[31] = used;
		for (uint32_t i = 0; i < count; i++) {
			s[i].strx = rand() % 50 ? at[rand() % NAMES] : used + (uint32_t)rand() % 9;
			s[i].type = rand() % 4 ? 0xf : rand() % 2 ? 0xe : 0x24;
			s[i].value = 0xffffff8000000000ull + (uint64_t)(rand() % 5000);
		}
		for (int i = 0; i < NAMES; i++) {
			const char *name = (const char *)kc + STRINGS + at[i];
			uint64_t a[2] = {0}, b[2] = {0};
			bool there = plain(kc, count, used, name, &a[0], &a[1]);
			CHECK(kc_symbol_range(kc, SIZE, kc, name, &b[0], &b[1]) == there);
			CHECK(!there || (a[0] == b[0] && a[1] == b[1]));
			hits += there;
		}
		uint64_t x, y;
		CHECK(!kc_symbol_range(kc, SIZE, kc, "_none", &x, &y));
		CHECK(!kc_symbol_range(kc, SIZE, NULL, "_name1", &x, &y));
		kc_symbols_done();
		mh[31] = SIZE;
		CHECK(!kc_symbol_range(kc, SIZE, kc, "_name1", &x, &y));
		mh[31] = used, mh[29] = SIZE;
		CHECK(!kc_symbol_range(kc, SIZE, kc, "_name1", &x, &y));
		kc_symbols_done();
		free(kc);
	}
	CHECK(hits > 1000);
	return 0;
}

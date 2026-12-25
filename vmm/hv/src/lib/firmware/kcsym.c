/*
 * Symbols of a kernel collection. The changes to the loaded kernel look up some 40 names among 50,000, so the first look makes a
 * table of all names of that Mach-O, and one of the addresses alone.
 */
#include <stdlib.h>
#include <string.h>
#include <xhyve/firmware/kcsym.h>

#define LC_SYMTAB 2

struct nlist { uint32_t strx; uint8_t type, sect; uint16_t desc; uint64_t value; };

static struct {
	const uint8_t *mh;
	const struct nlist *sym;
	const char *strings;
	uint32_t *slots, mask;	/* numbers of symbols + 1 */
	uint64_t *values;
	uint32_t count;
} table;

static uint32_t
hash(const char *s)
{
	uint32_t h = 2166136261u;

	for (; *s != 0; s++)
		h = (h ^ (uint8_t)*s) * 16777619u;
	return h ^ h >> 15;
}

void
kc_symbols_done(void)
{
	free(table.slots);
	free(table.values);
	memset(&table, 0, sizeof(table));
}

static bool
fill(const uint8_t *kc, size_t kc_size, const uint8_t *mh)
{
	const uint8_t *lc = mh + 32;
	const uint32_t *symtab = NULL;
	uint32_t slots = 1024;

	kc_symbols_done();
	for (uint32_t i = 0; i < ((const uint32_t *)mh)[4]; i++, lc += ((const uint32_t *)lc)[1])
		if (((const uint32_t *)lc)[0] == LC_SYMTAB)
			symtab = (const uint32_t *)lc;
	if (symtab == NULL || symtab[2] + (uint64_t)symtab[3] * sizeof(struct nlist) > kc_size ||
	    (uint64_t)symtab[4] + symtab[5] > kc_size || symtab[5] == 0 || kc[symtab[4] + symtab[5] - 1] != 0 || symtab[3] > 1u << 24)
		return false;
	while (slots < 2 * symtab[3])
		slots *= 2;
	table.slots = calloc(slots, sizeof(*table.slots));
	table.values = malloc((symtab[3] + 1) * sizeof(*table.values));
	if (table.slots == NULL || table.values == NULL)
		return false;
	table.mask = slots - 1;
	table.sym = (const struct nlist *)(kc + symtab[2]);
	table.strings = (const char *)kc + symtab[4];
	for (uint32_t i = 0; i < symtab[3]; i++) {
		if ((table.sym[i].type & 0xee) != 0xe)
			continue;
		table.values[table.count++] = table.sym[i].value;
		if (table.sym[i].strx >= symtab[5])
			continue;
		uint32_t at = hash(table.strings + table.sym[i].strx) & table.mask;
		while (table.slots[at] != 0)
			at = (at + 1) & table.mask;
		table.slots[at] = i + 1;
	}
	table.mh = mh;
	return true;
}

bool
kc_symbol_range(const uint8_t *kc, size_t kc_size, const uint8_t *mh, const char *name, uint64_t *start, uint64_t *end)
{
	uint64_t next = ~0ull;
	int found = 0;

	if (mh == NULL || (mh != table.mh && !fill(kc, kc_size, mh)))
		return false;
	for (uint32_t at = hash(name) & table.mask; table.slots[at] != 0; at = (at + 1) & table.mask) {
		const struct nlist *s = &table.sym[table.slots[at] - 1];
		if (strcmp(table.strings + s->strx, name) == 0) {
			*start = s->value;
			found++;
		}
	}
	if (found != 1)
		return false;
	for (uint32_t i = 0; i < table.count; i++)
		if (table.values[i] > *start && table.values[i] < next)
			next = table.values[i];
	*end = next;
	return next != ~0ull;
}

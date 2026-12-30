/*
 * UVM_VMM_THREADS=1: when the VM is ended from outside, where each thread of a macOS kernel for Intel that doesn't run right now waits: the return addresses on its kernel stack, with
 * the kernel's own symbols. For a guest that hangs in its shutdown, when no program is left in it to ask.
 *
 * Nothing about a thread's layout is known here, as it changes with each release. The list "threads" leads through all of them, and near a thread's place in that list stands the address of its
 * stack, which is known by what macOS leaves at the stack's upper end: eight registers, of which the last lies in the kernel and two in the stack itself.
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/uvm_threads.h>

#define STACK 0x4000ull
#define NEAR 0x800ull

static struct symbol { uint64_t at; const char *name; } *symbols;
static size_t count;
static uint64_t list;

static int
by_address(const void *a, const void *b)
{
	uint64_t x = ((const struct symbol *)a)->at, y = ((const struct symbol *)b)->at;
	return ((x > y) - (x < y));
}

void
uvm_threads_kernel(const uint8_t *mh, const uint8_t *file, size_t size)
{
	struct nlist { uint32_t strx; uint8_t type, sect; uint16_t desc; uint64_t value; };
	const uint32_t *lc = (const uint32_t *)(mh + 32), *tab = NULL;

	if (getenv("UVM_VMM_THREADS") == NULL || symbols != NULL)
		return;
	for (uint32_t i = 0; i < ((const uint32_t *)mh)[4]; i++, lc += lc[1] / 4)
		if (lc[0] == 2)
			tab = lc;
	if (tab == NULL || tab[2] + (uint64_t)tab[3] * sizeof(struct nlist) > size || (uint64_t)tab[4] + tab[5] > size || tab[5] == 0)
		return;
	char *names = malloc(tab[5]);
	if (names == NULL || (symbols = calloc(tab[3], sizeof(*symbols))) == NULL)
		return;
	memcpy(names, file + tab[4], tab[5]);
	names[tab[5] - 1] = 0;
	const struct nlist *n = (const struct nlist *)(file + tab[2]);
	for (uint32_t i = 0; i < tab[3]; i++)
		if ((n[i].type & 0xee) == 0xe && n[i].strx < tab[5]) {
			symbols[count++] = (struct symbol){ n[i].value, names + n[i].strx };
			if (strcmp(names + n[i].strx, "_threads") == 0)
				list = n[i].value;
		}
	qsort(symbols, count, sizeof(*symbols), by_address);
}

static bool
get(uint64_t cr3, uint64_t va, void *to, size_t n)
{
	uint64_t at = cr3 & 0xffffffffff000ull;
	const uint8_t *page;

	if (((va + n - 1) ^ va) >> 12)
		return (false);
	for (int shift = 39; shift >= 12; shift -= 9) {
		if ((page = xh_vm_map_gpa(at, 4096)) == NULL)
			return (false);
		uint64_t entry = ((const uint64_t *)page)[va >> shift & 511];
		if (!(entry & 1))
			return (false);
		at = entry & 0xffffffffff000ull;
		if (shift < 39 && shift > 12 && entry & 0x80) {
			at = (at & ~((1ull << shift) - 1)) | (va & ((1ull << shift) - 1) & ~4095ull);
			break;
		}
	}
	if ((page = xh_vm_map_gpa(at, 4096)) == NULL)
		return (false);
	memcpy(to, page + (va & 4095), n);
	return (true);
}

static bool
text(uint64_t a)
{
	return ((a > 0xffffff8000200000ull && a < 0xffffff8001000000ull) || (a > 0xffffff7f80000000ull && a < 0xffffff8000000000ull));
}

static void
say(uint64_t a)
{
	size_t low = 0, high = count;
	while (low < high) {
		size_t middle = (low + high) / 2;
		if (symbols[middle].at <= a)
			low = middle + 1;
		else
			high = middle;
	}
	if (low > 0 && a >= 0xffffff8000200000ull)
		fprintf(stderr, " %s+%llu", symbols[low - 1].name + 1, (unsigned long long)(a - symbols[low - 1].at));
	else
		fprintf(stderr, " 0x%llx", (unsigned long long)a);
}

static bool
stack_of(uint64_t cr3, uint64_t link, uint64_t saved[8])
{
	uint64_t v;

	for (uint64_t at = link - NEAR; at < link + NEAR; at += 8) {
		if (!get(cr3, at, &v, 8) || v & 4095 || v < 0xffffff8000000000ull)
			continue;
		for (uint64_t off = STACK - 64; off > STACK - 512; off -= 8)
			if (get(cr3, v + off, saved, 64) && text(saved[7]) && saved[1] > v && saved[1] < v + STACK && saved[2] >= saved[1] && saved[2] < v + STACK)
				return (true);
	}
	return (false);
}

/* What a thread that ends a disk's use holds on to: things on its stack that have a name, as a file has, with their first bytes. */
static void
names(uint64_t cr3, uint64_t from, uint64_t to)
{
	uint64_t seen[64], p, q, thing[30];
	char name[48];
	int n = 0;

	for (uint64_t at = from; at < to && n < 64; at += 8) {
		bool known = false;
		if (!get(cr3, at, &p, 8) || p & 7 || p < 0xffffff8000000000ull || text(p) || (p >= from && p < to))
			continue;
		for (int i = 0; i < n; i++)
			known |= seen[i] == p;
		if (known || !get(cr3, p, thing, sizeof(thing)))
			continue;
		seen[n++] = p;
		for (int i = 0; i < 30; i++) {
			size_t length = 0;
			q = thing[i];
			if (q < 0xffffff8000000000ull || text(q) || !get(cr3, q, name, sizeof(name)))
				continue;
			while (length < sizeof(name) && name[length] > ' ' && name[length] < 127)
				length++;
			if (length < 3 || length == sizeof(name) || name[length] != 0)
				continue;
			fprintf(stderr, "UVM-THREAD   0x%llx has at %d the name %s:", (unsigned long long)p, i * 8, name);
			for (int j = 0; j < 30; j++)
				fprintf(stderr, " %llx", (unsigned long long)thing[j]);
			fprintf(stderr, "\n");
		}
	}
}

void
uvm_threads_say(uint64_t cr3)
{
	uint64_t link = 0, saved[8], frame[2], back = 0, place = 0;
	int seen = 0, shown = 0;

	if (list == 0 || !get(cr3, list, &link, 8)) {
		fprintf(stderr, "UVM-THREADS: no list at 0x%llx, cr3 0x%llx, %zu symbols\n", (unsigned long long)list, (unsigned long long)cr3, count);
		return;
	}
	/* The list names the threads themselves; where in one its next and its previous neighbour stand, the first one shows, whose previous one is the list. */
	while (place < NEAR && !(get(cr3, link + place + 8, &back, 8) && back == list))
		place += 8;
	if (place == NEAR) {
		fprintf(stderr, "UVM-THREADS: a list of another form\n");
		return;
	}
	for (; link != list && link != 0 && seen < 4000; seen++) {
		if (stack_of(cr3, link, saved)) {
			fprintf(stderr, "UVM-THREAD %d:", seen);
			say(saved[7]);
			frame[0] = saved[2];
			int deep = 0;
			for (; deep < 24 && get(cr3, frame[0], frame, 16) && text(frame[1]); deep++)
				say(frame[1]);
			fprintf(stderr, "\n");
			if (deep > 12)
				names(cr3, saved[1], saved[1] + STACK);
			shown++;
		}
		if (!get(cr3, link + place, &link, 8))
			break;
	}
	fprintf(stderr, "UVM-THREADS %d, %d with a stack\n", seen, shown);
}

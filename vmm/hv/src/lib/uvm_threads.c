/*
 * UVM_VMM_THREADS=1: when the VM is ended from outside, where each thread of a macOS kernel for Intel that doesn't run right now waits: the return addresses on its kernel stack, with
 * the kernel's own symbols. For a guest that hangs in its shutdown, when no program is left in it to ask.
 *
 * Nothing about a thread's layout is known here, as it changes with each release. The list "threads" leads through all of them, and near a thread's place in that list stands the address of its
 * stack, which is known by what macOS leaves at the stack's upper end: eight registers, of which the last lies in the kernel and two in the stack itself.
 *
 * UVM_VMM_ROOT=SECONDS: who takes hold of the root disk's top folder and never lets go. The kernel counts there who is at work with it (v_iocount), and a shutdown waits until nobody is.
 * A thread of ours looks at that count all the time. When it has not come back for that long, the lines say what ran on each processor as it rose.
 */
#include <pthread.h>
#include <time.h>
#include <unistd.h>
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

static void *root_watch(void *unused);
static void program_of(uint64_t cr3, const uint64_t thread[256], char name[17]);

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

	if ((getenv("UVM_VMM_THREADS") == NULL && getenv("UVM_VMM_ROOT") == NULL) || symbols != NULL)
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
	pthread_t thread;
	if (getenv("UVM_VMM_ROOT") != NULL && pthread_create(&thread, NULL, root_watch, NULL) == 0)
		pthread_detach(thread);
}

static const void *
place(uint64_t cr3, uint64_t va)
{
	uint64_t at = cr3 & 0xffffffffff000ull;
	const uint8_t *page;

	for (int shift = 39; shift >= 12; shift -= 9) {
		if ((page = xh_vm_map_gpa(at, 4096)) == NULL)
			return (NULL);
		uint64_t entry = ((const uint64_t *)page)[va >> shift & 511];
		if (!(entry & 1))
			return (NULL);
		at = entry & 0xffffffffff000ull;
		if (shift < 39 && shift > 12 && entry & 0x80) {
			at = (at & ~((1ull << shift) - 1)) | (va & ((1ull << shift) - 1) & ~4095ull);
			break;
		}
	}
	page = xh_vm_map_gpa(at, 4096);
	return (page != NULL ? page + (va & 4095) : NULL);
}

static bool
get(uint64_t cr3, uint64_t va, void *to, size_t n)
{
	const void *from = ((va + n - 1) ^ va) >> 12 ? NULL : place(cr3, va);

	if (from == NULL)
		return (false);
	memcpy(to, from, n);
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

static bool
heap(uint64_t a)
{
	return (!(a & 7) && a >= 0xffffff8000000000ull && a < 0xfffffffffffff000ull && !text(a));
}

/* The names that a thing of N words holds, and up to DEPTH steps on. */
static void
names(uint64_t cr3, uint64_t top, uint64_t at, int n, int depth)
{
	uint64_t q;
	char name[64];

	for (int i = 0; i < n; i++) {
		size_t length = 0;
		if (!get(cr3, at + (uint64_t)i * 8, &q, 8) || q < 0xffffff8000000000ull || text(q))
			continue;
		while (length < sizeof(name) - 1 && get(cr3, q + length, name + length, 1) && name[length] >= ' ' && name[length] < 127)
			length++;
		if (length >= 3 && length < sizeof(name) - 1 && name[length] == 0)
			fprintf(stderr, "UVM-THREAD   0x%llx: 0x%llx+%d %s\n", (unsigned long long)top, (unsigned long long)at, i * 8, name);
		else if (depth > 0 && heap(q))
			names(cr3, top, q, 64, depth - 1);
	}
}

/* What a thread that ends a disk's use holds on to: the things that its stack points to. */
static void
things(uint64_t cr3, uint64_t from, uint64_t to)
{
	uint64_t seen[40], p, word;
	int n = 0;

	for (uint64_t at = from; at < to && n < 40; at += 8) {
		bool known = false;
		if (!get(cr3, at, &p, 8) || !heap(p) || (p >= from && p < to))
			continue;
		for (int i = 0; i < n; i++)
			known |= seen[i] == p;
		if (known || !get(cr3, p, &word, 8))
			continue;
		seen[n++] = p;
		fprintf(stderr, "UVM-THREAD   0x%llx at %llu:", (unsigned long long)p, (unsigned long long)(at - from));
		for (int j = 0; j < 32; j++)
			fprintf(stderr, " %llx", (unsigned long long)(get(cr3, p + (uint64_t)j * 8, &word, 8) ? word : 0));
		fprintf(stderr, "\n");
		names(cr3, p, p, 32, 1);
	}
}

void
uvm_threads_say(uint64_t cr3)
{
	uint64_t link = 0, saved[8], frame[2], back = 0, place = 0;
	int seen = 0, shown = 0;

	if (getenv("UVM_VMM_THREADS") == NULL)
		return;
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
			uint64_t thread[256];
			char name[17] = "?";
			if (get(cr3, link, thread, sizeof(thread)))
				program_of(cr3, thread, name);
			fprintf(stderr, "UVM-THREAD %d %s:", seen, name);
			say(saved[7]);
			frame[0] = saved[2];
			int deep = 0;
			for (; deep < 24 && get(cr3, frame[0], frame, 16) && text(frame[1]); deep++)
				say(frame[1]);
			fprintf(stderr, "\n");
			if (deep > 12)
				things(cr3, saved[1], saved[1] + 0x600);
			shown++;
		}
		if (!get(cr3, link + place, &link, 8))
			break;
	}
	fprintf(stderr, "UVM-THREADS %d, %d with a stack\n", seen, shown);
}

#define KERNEL 0xffffff8000000000ull
#define IOCOUNT 0x64
#define PROCESSORS 8
#define WORDS (STACK / 8)

static uint64_t
symbol(const char *name)
{
	for (size_t i = 0; i < count; i++)
		if (strcmp(symbols[i].name, name) == 0)
			return (symbols[i].at);
	return (0);
}

static double
now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return ((double)t.tv_sec + (double)t.tv_nsec / 1e9);
}

/* The program that a thread belongs to: the one of the kernel's list whose task the thread names. */
static void
program_of(uint64_t cr3, const uint64_t thread[256], char name[17])
{
	static int comm = -1, task;
	uint64_t p = 0, t;
	char s[17];

	strcpy(name, "?");
	if (comm < 0 && get(cr3, symbol("_kernproc"), &p, 8) && p != 0)
		for (int i = 0x100; i < 0x600 && comm < 0; i += 4)
			if (get(cr3, p + (uint64_t)i, s, 12) && memcmp(s, "kernel_task", 12) == 0)
				comm = i;
	if (comm < 0)
		return;
	task = get(cr3, p != 0 ? p + 16 : 0, &t, 8) && !heap(t) ? 24 : task != 0 ? task : 16;
	if (!get(cr3, symbol("_allproc"), &p, 8))
		return;
	for (int n = 0; p != 0 && n < 2000; n++) {
		if (!get(cr3, p + (uint64_t)task, &t, 8))
			return;
		for (int i = 0; heap(t) && i < 256; i++)
			if (thread[i] == t) {
				for (int j = 0; j < 16; j++)
					if (!get(cr3, p + (uint64_t)comm + (uint64_t)j, name + j, 1))
						name[j] = 0;
				name[16] = 0;
				return;
			}
		if (!get(cr3, p, &p, 8))
			return;
	}
}

static void *
root_watch(void *unused)
{
	static struct { uint64_t at, thread[256], stack[WORDS]; } ran[PROCESSORS];
	uint64_t root_at = symbol("_rootvnode"), tables = symbol("_IdlePML4"), processors = symbol("_cpu_data_ptr"), cr3 = 0, root = 0, v, data;
	const volatile int32_t *held = NULL;
	double risen = 0, began = now(), patience = atof(getenv("UVM_VMM_ROOT"));
	int32_t least = 0, floor = 0;
	bool known = false;
	int n = 0;

	(void)unused;
	if (root_at == 0 || tables == 0 || processors == 0) {
		fprintf(stderr, "UVM-ROOT: this kernel has no names for it\n");
		return (NULL);
	}
	while (held == NULL) {
		const uint64_t *p = xh_vm_map_gpa(tables - KERNEL, 8);
		cr3 = p != NULL && *p > KERNEL ? *p - KERNEL : 0;
		if (cr3 != 0 && get(cr3, root_at, &root, 8) && heap(root))
			held = place(cr3, root + IOCOUNT);
		usleep(100);
	}
	fprintf(stderr, "UVM-ROOT: the top folder is at 0x%llx, held %d times\n", (unsigned long long)root, *held);
	for (;;) {
		int32_t c = *held;
		if (c <= floor) {
			if (known && c < floor) {
				fprintf(stderr, "UVM-ROOT: let go of, %d are left\n", c);
				floor = c;
			}
			known = false;
			risen = 0;
			continue;
		}
		if (risen == 0) {
			risen = now();
			least = c;
			for (n = 0; n < PROCESSORS; n++) {
				ran[n].at = 0;
				if (!get(cr3, processors + (uint64_t)n * 8, &data, 8) || data == 0 || !get(cr3, data + 8, &v, 8) || v < KERNEL)
					continue;
				ran[n].at = v;
				for (int i = 0; i < 256; i++)
					if (!get(cr3, v + (uint64_t)i * 8, &ran[n].thread[i], 8))
						ran[n].thread[i] = 0;
			}
			for (n = 0; n < PROCESSORS; n++) {
				uint64_t saved[8];
				memset(ran[n].stack, 0, sizeof(ran[n].stack));
				for (int i = 0; ran[n].at != 0 && i < 256; i++) {
					uint64_t s = ran[n].thread[i];
					if (s & 4095 || !heap(s) || !get(cr3, s + STACK - 64, saved, 8))
						continue;
					bool on_top = false;
					for (uint64_t off = STACK - 64; off > STACK - 512 && !on_top; off -= 8)
						on_top = get(cr3, s + off, saved, 64) && text(saved[7]) && saved[1] > s && saved[1] < s + STACK && saved[2] >= saved[1] && saved[2] < s + STACK;
					if (!on_top)
						continue;
					for (int k = 0; k < (int)WORDS; k += 512)
						get(cr3, s + (uint64_t)k * 8, &ran[n].stack[k], 4096);
					break;
				}
			}
			continue;
		}
		if (c < least)
			least = c;
		if (known || now() - risen < patience)
			continue;
		known = true;
		fprintf(stderr, "UVM-ROOT: held %d times without an end since %.3f s after the VM's start\n", least, risen - began);
		for (n = 0; n < PROCESSORS; n++) {
			char name[17];
			if (ran[n].at == 0)
				continue;
			program_of(cr3, ran[n].thread, name);
			fprintf(stderr, "UVM-ROOT %d %s:", n, name);
			for (int k = (int)WORDS - 1, said = 0; k > 0 && said < 60; k--)
				if (text(ran[n].stack[k])) {
					say(ran[n].stack[k]);
					said++;
				}
			fprintf(stderr, "\n");
		}
		floor = least;
		risen = 0;
	}
}

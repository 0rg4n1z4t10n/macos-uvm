/* Which memory hv_vm_map takes, without a processor in the VM: blocks of 2 MB from VM_FLAGS_SUPERPAGE_SIZE_2MB, lined up in the guest's
 * memory or not, whole or in part, and as another mapping of the same memory. One line each with what every call answered.
 * hvmap parts: whether a part of a mapped block can be changed. hvmap FLAGS: a block that is mapped with FLAGS first, then split.
 * hvmap count [MOST]: how many there are. hvmap steps FILE: what handing them over costs. hvmap alias: blocks through a second mapping. hvmap refused: plain memory where a block was refused. Build like hvbench.c. */
#include <Hypervisor/hv.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define MB (1ull << 20)
#define ALL (HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC)

static uint64_t next = 256 * MB;

static uint8_t *block(size_t size)
{
	mach_vm_address_t a = 0;
	kern_return_t kr = mach_vm_allocate(mach_task_self(), &a, size, VM_FLAGS_ANYWHERE | VM_FLAGS_SUPERPAGE_SIZE_2MB);

	if (kr != KERN_SUCCESS)
		printf("mach_vm_allocate: %d (%s)\n", kr, mach_error_string(kr));
	return kr == KERN_SUCCESS ? (uint8_t *)a : NULL;
}

static void region(const uint8_t *p)
{
	vm_address_t a = (vm_address_t)p;
	vm_size_t size = 0;
	natural_t depth = 9;
	vm_region_submap_info_data_64_t i;
	mach_msg_type_number_t n = VM_REGION_SUBMAP_INFO_COUNT_64;

	if (vm_region_recurse_64(mach_task_self(), &a, &size, &depth, (vm_region_recurse_info_t)&i, &n) == KERN_SUCCESS)
		printf("  [region %+lld KB, %llu KB, prot %d/%d, share mode %d, wired %u, offset %llu]\n", (long long)(a - (vm_address_t)p) / 1024,
		    (unsigned long long)size >> 10, i.protection, i.max_protection, i.share_mode, i.user_wired_count, i.offset);
	else
		printf("\n");
}

static hv_return_t map(const char *what, uint8_t *p, uint64_t shift, size_t size, unsigned flags)
{
	hv_return_t r;

	if (p == NULL)
		return 1;
	r = hv_vm_map(p, next + shift, size, flags);
	printf("%-58s 0x%x", what, (unsigned)r);
	region(p);
	next += 64 * MB;
	fflush(stdout);
	return r;
}

static uint8_t *shared;

static void *several(void *arg)
{
	uint64_t i = (uint64_t)(uintptr_t)arg;
	unsigned bad = 0, last = 0;

	for (uint64_t k = i; k < 64; k += 4) {
		hv_return_t r = hv_vm_map(shared + k * MB / 2, 8192 * MB + k * MB / 2, MB / 2, ALL);
		if (r != HV_SUCCESS)
			bad++, last = (unsigned)r;
	}
	printf("thread %llu of 4, 16 pieces of 512 KB at the same time: %u refused, 0x%x\n", i, bad, last);
	return NULL;
}

/* A mapping that no longer is the whole block can't become one large entry. */
static void parts(void)
{
	uint64_t at = next;

	if (map("one block, lined up", block(2 * MB), 0, 2 * MB, ALL) != HV_SUCCESS)
		return;
	printf("its last 4 KB not executable: 0x%x\n", (unsigned)hv_vm_protect(at + 2 * MB - 4096, 4096, HV_MEMORY_READ | HV_MEMORY_WRITE));
	printf("and executable again: 0x%x\n", (unsigned)hv_vm_protect(at + 2 * MB - 4096, 4096, ALL));
	printf("its first 4 KB not executable: 0x%x\n", (unsigned)hv_vm_protect(at, 4096, HV_MEMORY_READ | HV_MEMORY_WRITE));
	printf("its first half read only: 0x%x\n", (unsigned)hv_vm_protect(at, MB, HV_MEMORY_READ));
	printf("without its last 4 KB: 0x%x\n", (unsigned)hv_vm_unmap(at + 2 * MB - 4096, 4096));
	printf("without its first half: 0x%x\n", (unsigned)hv_vm_unmap(at, MB));
	printf("without the rest: 0x%x\n", (unsigned)hv_vm_unmap(at + MB, MB - 4096));
	at = next;
	if (map("four blocks in one call", block(8 * MB), 0, 8 * MB, ALL) == HV_SUCCESS)
		for (int i = 0; i < 4; i++)
			printf("4 KB of number %d not executable: 0x%x\n", i, (unsigned)hv_vm_protect(at + (uint64_t)i * 2 * MB + 2 * MB - 4096, 4096, HV_MEMORY_READ | HV_MEMORY_WRITE));
}

/* A block that is mapped with FLAGS first, then in two parts. */
static int split(unsigned flags)
{
	uint64_t at = next;
	hv_return_t a, b;
	char what[64];

	snprintf(what, sizeof(what), "one block with flags %u", flags);
	if (map(what, block(2 * MB), 0, 2 * MB, flags) != HV_SUCCESS)
		return 1;
	a = hv_vm_protect(at + 2 * MB - 4096, 4096, HV_MEMORY_READ | HV_MEMORY_WRITE);
	b = hv_vm_protect(at, 2 * MB - 4096, ALL);
	printf("in two parts: 0x%x 0x%x\n", (unsigned)a, (unsigned)b);
	return a != HV_SUCCESS || b != HV_SUCCESS;
}

/* A second mapping of a block, through a memory entry, doesn't say that it is a large page. */
static int alias(uint64_t shift, size_t size)
{
	uint8_t *p = block(2 * MB);
	mach_vm_size_t whole = 2 * MB;
	mach_vm_address_t a = 0;
	mach_port_t entry = MACH_PORT_NULL;
	kern_return_t kr;
	char what[64];

	if (p == NULL)
		return 1;
	kr = mprotect(p, 2 * MB, PROT_READ | PROT_WRITE | PROT_EXEC);
	printf("mprotect rwx: %d\n", kr);
	kr = mach_make_memory_entry_64(mach_task_self(), &whole, (mach_vm_address_t)p, VM_PROT_ALL, &entry, MACH_PORT_NULL);
	printf("mach_make_memory_entry_64: %d (%s), %llu KB\n", kr, mach_error_string(kr), (unsigned long long)whole >> 10);
	if (kr == KERN_SUCCESS)
		kr = mach_vm_map(mach_task_self(), &a, whole, 0, VM_FLAGS_ANYWHERE, entry, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_ALL, VM_INHERIT_NONE);
	printf("mach_vm_map: %d (%s)\n", kr, mach_error_string(kr));
	if (kr != KERN_SUCCESS)
		return 1;
	p[MB + 7] = 0x5a;
	printf("the second mapping has %s\n", ((uint8_t *)a)[MB + 7] == 0x5a ? "the same memory" : "OTHER MEMORY");
	snprintf(what, sizeof(what), "%zu KB of it, %llu KB off", size >> 10, (unsigned long long)shift >> 10);
	return map(what, (uint8_t *)a, shift, size, ALL) != HV_SUCCESS;
}

/* Plain memory where a block was refused. */
static void refused(void)
{
	uint64_t at = next;

	map("one block, 1 MB off", block(2 * MB), MB, 2 * MB, ALL);
	next = at;
	map("plain memory there", mmap(NULL, 2 * MB, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0), MB, 2 * MB, ALL);
	at = next;
	uint8_t *p = block(2 * MB);
	map("one block, 1 MB off", p, MB, 2 * MB, ALL);
	next = at;
	printf("%s\n", mmap(p, 2 * MB, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) == p ? "plain memory in its place" : "NOT replaced");
	map("and mapped there", p, MB, 2 * MB, ALL);
}

static double ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec * 1e3 + (double)t.tv_nsec / 1e6;
}

/* How many blocks the Mac has to give, and how long each 128 of them take. */
static void count(int most)
{
	double start = ms(), worst = 0;
	int n = 0;

	for (; n < most; n++) {
		mach_vm_address_t a = 0;
		double t = ms();
		kern_return_t kr = mach_vm_allocate(mach_task_self(), &a, 2 * MB, VM_FLAGS_ANYWHERE | VM_FLAGS_SUPERPAGE_SIZE_2MB);

		t = ms() - t;
		if (kr != KERN_SUCCESS) {
			printf("after %d: %d (%s), took %.1f ms\n", n, kr, mach_error_string(kr), t);
			break;
		}
		worst = t > worst ? t : worst;
		if (n % 128 == 127) {
			printf("%d: %.0f ms, the slowest %.1f\n", n + 1, ms() - start, worst);
			start = ms(), worst = 0;
		}
	}
}

/* What each step of handing 32 blocks to the guest costs, one by one and all at once, and then the first and second use here. */
static void steps(const char *file)
{
	enum { N = 32 };
	mach_port_t entry[2 * N];
	uint64_t gpa = 1024 * MB;
	int fd = open(file, O_RDONLY);
	double t;

	for (int i = 0; i < 2 * N; i++) {
		uint8_t *p = block(2 * MB);
		mach_vm_size_t size = 2 * MB;

		if (p == NULL)
			return;
		memset(p, 0, 2 * MB);
		mprotect(p, 2 * MB, PROT_READ | PROT_WRITE | PROT_EXEC);
		mach_make_memory_entry_64(mach_task_self(), &size, (mach_vm_address_t)p, VM_PROT_ALL, &entry[i], MACH_PORT_NULL);
	}
	for (int whole = 0; whole < 2; whole++) {
		uint8_t *base = mmap(NULL, (N + 1) * 2 * MB, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
		hv_return_t r = HV_SUCCESS;
		double here = 0, guest = 0;

		base = (uint8_t *)(((uintptr_t)base + 2 * MB - 1) & ~(2 * MB - 1));
		for (int i = 0; i < N; i++) {
			mach_vm_address_t at = (mach_vm_address_t)base + (uint64_t)i * 2 * MB;

			t = ms();
			mach_vm_map(mach_task_self(), &at, 2 * MB, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, entry[whole * N + i], 0, FALSE, VM_PROT_DEFAULT, VM_PROT_ALL, VM_INHERIT_NONE);
			here += ms() - t;
			if (whole)
				continue;
			t = ms();
			r |= hv_vm_map(base + (uint64_t)i * 2 * MB, gpa + (uint64_t)(2 * i + 1) * MB, 2 * MB, ALL);
			guest += ms() - t;
		}
		if (whole) {
			t = ms();
			r = hv_vm_map(base, gpa + MB, N * 2 * MB, ALL);
			guest = ms() - t;
		}
		printf("%s: mach_vm_map %.1f ms, hv_vm_map %.1f ms (0x%x)", whole ? "32 blocks at once" : "32 blocks one by one", here, guest, (unsigned)r);
		for (int round = 0; round < 2; round++) {
			t = ms();
			for (uint64_t i = 0; i < N * 2 * MB; i += 4096)
				base[i] = (uint8_t)round;
			printf(", a write to each page %.1f ms", ms() - t);
		}
		for (int round = 0; fd >= 0 && round < 2; round++) {
			t = ms();
			ssize_t got = pread(fd, base, 50 * MB, 0);
			printf(", %zd MB of a file %.1f ms", got >> 20, ms() - t);
		}
		printf("\n");
		gpa += 128 * MB;
	}
}

int main(int argc, char **argv)
{
	int failed = 0;
	pthread_t t[4];
	uint8_t *p, *q, *plain = mmap(NULL, 32 * MB, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	mach_vm_address_t a = 0;
	mach_vm_size_t size = 2 * MB;
	mach_port_t entry = MACH_PORT_NULL;
	vm_prot_t now, most;
	kern_return_t kr;

	setvbuf(stdout, NULL, _IOLBF, 0);
	if (argc > 1 && strcmp(argv[1], "count") == 0) {
		count(argc > 2 ? atoi(argv[2]) : 2048);
		return 0;
	}
	printf("hv_vm_create 0x%x\n", (unsigned)hv_vm_create(HV_VM_DEFAULT));
	if (argc > 1 && strcmp(argv[1], "parts") == 0) {
		parts();
		printf("hv_vm_destroy 0x%x\n", (unsigned)hv_vm_destroy());
		return 0;
	}
	if (argc > 1) {
		if (strcmp(argv[1], "refused") == 0)
			refused();
		else if (strcmp(argv[1], "steps") == 0)
			steps(argc > 2 ? argv[2] : "/dev/null");
		else if (strcmp(argv[1], "alias") == 0)
			failed = alias(MB, 2 * MB) | alias(0, MB) << 1 | alias(0, 2 * MB) << 2;
		else
			failed = split((unsigned)atoi(argv[1]));
		printf("hv_vm_destroy 0x%x\n", (unsigned)hv_vm_destroy());
		return failed;
	}
	map("plain, 32 MB", plain, 0, 32 * MB, ALL);
	map("one block, lined up", block(2 * MB), 0, 2 * MB, ALL);
	map("one block, 1 MB off", block(2 * MB), MB, 2 * MB, ALL);
	map("one block, read and write only", block(2 * MB), 0, 2 * MB, HV_MEMORY_READ | HV_MEMORY_WRITE);
	map("one block, read only", block(2 * MB), 0, 2 * MB, HV_MEMORY_READ);
	map("half a block", block(2 * MB), 0, MB, ALL);
	map("the other half", (p = block(2 * MB)) ? p + MB : NULL, 0, MB, ALL);
	map("4 KB of a block", block(2 * MB), 0, 4096, ALL);
	map("four blocks in one call", block(8 * MB), 0, 8 * MB, ALL);
	if ((p = block(2 * MB)) != NULL) {
		kr = mprotect(p, 2 * MB, PROT_READ | PROT_WRITE | PROT_EXEC);
		printf("mprotect rwx: %d\n", kr);
		map("one block, executable for the host too", p, 0, 2 * MB, ALL);
	}
	if ((p = block(2 * MB)) != NULL) {
		kr = mach_vm_remap(mach_task_self(), &a, 2 * MB, 0, VM_FLAGS_ANYWHERE, mach_task_self(), (mach_vm_address_t)p, FALSE, &now, &most, VM_INHERIT_SHARE);
		printf("mach_vm_remap: %d (%s), prot %d/%d\n", kr, mach_error_string(kr), now, most);
		if (kr == KERN_SUCCESS) {
			q = (uint8_t *)a;
			memset(p, 0x5a, 2 * MB);
			printf("the remapped memory is %s\n", q[MB + 5] == 0x5a ? "the same" : "ANOTHER");
			map("a block's second mapping, 1 MB off", q, MB, 2 * MB, ALL);
		}
	}
	if ((p = block(2 * MB)) != NULL) {
		kr = mach_make_memory_entry_64(mach_task_self(), &size, (mach_vm_address_t)p, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_EXECUTE, &entry, MACH_PORT_NULL);
		printf("mach_make_memory_entry_64: %d (%s), %llu KB\n", kr, mach_error_string(kr), size >> 10);
		a = 0;
		if (kr == KERN_SUCCESS)
			kr = mach_vm_map(mach_task_self(), &a, size, 0, VM_FLAGS_ANYWHERE, entry, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_ALL, VM_INHERIT_SHARE);
		printf("mach_vm_map: %d (%s)\n", kr, mach_error_string(kr));
		if (kr == KERN_SUCCESS)
			map("a block through a memory entry, 1 MB off", (uint8_t *)a, MB, 2 * MB, ALL);
	}
	shared = plain;
	for (uintptr_t i = 0; i < 4; i++)
		pthread_create(&t[i], NULL, several, (void *)i);
	for (int i = 0; i < 4; i++)
		pthread_join(t[i], NULL);
	mlock(plain, 2 * MB);
	map("plain, locked, 2 MB", plain, 0, 2 * MB, ALL);
	printf("hv_vm_destroy 0x%x\n", (unsigned)hv_vm_destroy());
	return 0;
}

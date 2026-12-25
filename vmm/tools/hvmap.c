/* Which memory hv_vm_map takes, without a processor in the VM: blocks of 2 MB from VM_FLAGS_SUPERPAGE_SIZE_2MB, lined up in the guest's
 * memory or not, whole or in part, and as another mapping of the same memory. One line each with what every call answered.
 * Build like hvbench.c. */
#include <Hypervisor/hv.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>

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
static int split;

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
	if (map("one block, not to be used yet", block(2 * MB), 0, 2 * MB, 0) == HV_SUCCESS) {
		hv_return_t a = hv_vm_protect(at + 2 * MB - 4096, 4096, HV_MEMORY_READ | HV_MEMORY_WRITE), b = hv_vm_protect(at, 2 * MB - 4096, ALL);
		printf("in two parts: 0x%x 0x%x\n", (unsigned)a, (unsigned)b);
		split = a == HV_SUCCESS && b == HV_SUCCESS;
	}
	at = next;
	if (map("four blocks in one call", block(8 * MB), 0, 8 * MB, ALL) == HV_SUCCESS)
		for (int i = 0; i < 4; i++)
			printf("4 KB of number %d not executable: 0x%x\n", i, (unsigned)hv_vm_protect(at + (uint64_t)i * 2 * MB + 2 * MB - 4096, 4096, HV_MEMORY_READ | HV_MEMORY_WRITE));
}

int main(int argc, char **argv)
{
	pthread_t t[4];
	uint8_t *p, *q, *plain = mmap(NULL, 32 * MB, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	mach_vm_address_t a = 0;
	mach_vm_size_t size = 2 * MB;
	mach_port_t entry = MACH_PORT_NULL;
	vm_prot_t now, most;
	kern_return_t kr;

	setvbuf(stdout, NULL, _IOLBF, 0);
	printf("hv_vm_create 0x%x\n", (unsigned)hv_vm_create(HV_VM_DEFAULT));
	if (argc > 1 && strcmp(argv[1], "parts") == 0) {
		parts();
		printf("hv_vm_destroy 0x%x\n", (unsigned)hv_vm_destroy());
		return !split;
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

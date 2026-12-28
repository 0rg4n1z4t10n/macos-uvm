/* The guest's memory. The engine wants all of it in one piece on the host, though the guest sees it with a gap below 4 GB. */
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_mem.h>
#include "engine.h"

#define LARGE_PAGE ((size_t)2 << 20)
#define MOST ((size_t)1 << 40)

uint8_t *uvm_engine_ram;
size_t uvm_engine_low, uvm_engine_high;

int
vmm_mem_init(void)
{
	return (0);
}

void *
vmm_mem_alloc(uint64_t gpa, size_t size)
{
	uint8_t *all, *object;

	if (uvm_engine_ram == NULL) {
		all = mmap(NULL, MOST, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
		if (all == MAP_FAILED)
			xhyve_abort("vmm_mem_alloc failed\n");
		uvm_engine_ram = (uint8_t *)roundup2((uintptr_t)all, LARGE_PAGE);
	}
	if (gpa != (uvm_engine_low == 0 ? 0 : 1ull << 32) || uvm_engine_high != 0 || size > MOST / 2)
		xhyve_abort("the engine can't have memory at %#llx\n", (unsigned long long)gpa);
	object = uvm_engine_ram + uvm_engine_low;
	if (mprotect(object, size, PROT_READ | PROT_WRITE) != 0)
		xhyve_abort("vmm_mem_alloc failed\n");
	*(gpa == 0 ? &uvm_engine_low : &uvm_engine_high) = size;
	return (object);
}

int
vmm_mem_file(uint64_t gpa, void *object, size_t size, int fd, off_t offset)
{
	(void)gpa;
	return (mmap(object, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, offset) == MAP_FAILED ? -1 : 0);
}

void
vmm_mem_free(uint64_t gpa, size_t size, void *object)
{
	(void)gpa;
	munmap(object, size);
}

void vmm_mem_protect(uint64_t gpa, size_t size) { (void)gpa, (void)size; }
void vmm_mem_unprotect(uint64_t gpa, size_t size) { (void)gpa, (void)size; }

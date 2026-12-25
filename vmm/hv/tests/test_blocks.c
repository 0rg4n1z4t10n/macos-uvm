/* vmm/vmm_mem.c with UVM_VMM_MEM_KEEPER: each 2 MB block is asked for once, at its first use, where it belongs, and keeps what a loader wrote. */
#include "check.h"
#include <pthread.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <mach/mach.h>
#undef __linux__
#ifndef KERN_SUCCESS
#define KERN_SUCCESS 0
#endif
#define mincore(a, b, c) mincore(a, b, (unsigned char *)(c))
#include "../src/lib/vmm/vmm_mem.c"

#define MB (1ull << 20)

static struct { uint64_t gpa, size; const uint8_t *hva; } maps[64];
static atomic_int nmaps, taken, left = 1000;
static bool leftover;

hv_return_t
hv_vm_map(const void *hva, uint64_t gpa, size_t size, unsigned flags)
{
	int i = atomic_fetch_add(&nmaps, 1);

	CHECK(flags == EVERYTHING);
	maps[i].gpa = gpa, maps[i].size = size, maps[i].hva = hva;
	return 0;
}

hv_return_t hv_vm_unmap(uint64_t gpa, size_t size) { (void)gpa; (void)size; return 0; }
hv_return_t hv_vm_protect(uint64_t gpa, size_t size, unsigned flags) { (void)gpa; (void)size; (void)flags; return 0; }

int
mach_vm_map(int task, mach_vm_address_t *at, uint64_t size, uint64_t mask, int flags, mach_port_t entry, uint64_t offset, int copy, int now, int most, int inherit)
{
	(void)task;
	CHECK(entry == 6 && size == 2 * MB && mask == 0 && flags == VM_FLAGS_OVERWRITE && offset == 0 && !copy && now == 3 && most == 7 && inherit == 2);
	CHECK(mmap((void *)*at, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == (void *)*at);
	if (leftover)
		((uint8_t *)*at)[size - 1] = 1;
	return 0;
}

int mach_port_deallocate(int task, mach_port_t entry) { (void)task; CHECK(entry == 6); return 0; }

bool vmm_keeper_there(void) { return atomic_load(&left) > 0; }

mach_port_t
vmm_keeper_block(void)
{
	if (atomic_fetch_sub(&left, 1) <= 0)
		return MACH_PORT_NULL;
	atomic_fetch_add(&taken, 1);
	return 6;
}

static uint8_t *low, *high;

static void *
guest(void *arg)
{
	for (uint64_t gpa = 0; gpa < 32 * MB; gpa += 4096) {
		vmm_mem_use(gpa, 4096, arg != NULL);
		__atomic_fetch_add((uint32_t *)(low + gpa), 1, __ATOMIC_RELAXED);
	}
	return NULL;
}

int
main(int argc, char **argv)
{
	(void)argc;
	uint64_t shift = MB;
	pthread_t t[4];

	setenv("UVM_VMM_MEM_KEEPER", "1", 1);
	if (getenv("NOTHING_THERE") != NULL)
		atomic_store(&left, 0);
	vmm_mem_init();
	low = vmm_mem_alloc(0, 32 * MB);
	high = vmm_mem_alloc(4ull << 30, 9 * MB);
	int before = atomic_load(&nmaps);
	if (getenv("NOTHING_THERE") != NULL) {
		CHECK(before == 2 && maps[0].size == 32 * MB && maps[1].size == 9 * MB && nrams == 0);
		vmm_mem_use(0, 32 * MB, true);
		CHECK(atomic_load(&nmaps) == 2 && taken == 0);
		return 0;
	}
	/* What isn't in a block is there from the start. */
	CHECK(before == 3);
	memset(low + 5 * MB, 0xa5, 4 * MB);
	vmm_mem_use(5 * MB, 4 * MB, false);
	CHECK(taken == 0);
	if (getenv("UVM_VMM_MEM_CHECK") != NULL) {
		vmm_mem_use(shift + 6 * MB, 1, true);
		CHECK(atomic_load(&checked) == 1 && atomic_load(&not_empty) == 0);
		leftover = true;
		vmm_mem_use(shift + 10 * MB, 1, true);
		CHECK(atomic_load(&checked) == 2 && atomic_load(&not_empty) == 1);
		return 0;
	}
	/* the guest's first use, then a device's */
	vmm_mem_use(shift + 6 * MB + 5, 1, true);
	CHECK(taken == 1 && maps[before].gpa == shift + 6 * MB && maps[before].size == 2 * MB && maps[before].hva == low + maps[before].gpa);
	vmm_mem_use(shift + 6 * MB, 4096, false);
	CHECK(taken == 1);
	vmm_mem_use(shift + 10 * MB - 1, 2, false);
	CHECK(taken == 3);
	vmm_mem_use((4ull << 30) + 8 * MB + 4096, 1, true);
	CHECK(taken == 4);
	vmm_mem_use(0, 32 * MB + 1, false);
	vmm_mem_use(1ull << 40, 1, true);
	vmm_mem_use(5 * MB, 4 * MB, false);
	for (uint64_t i = 4 * MB; i < 10 * MB; i++)
		CHECK(low[i] == (i >= 5 * MB && i < 9 * MB ? 0xa5 : 0));
	memset(low + 5 * MB, 0, 4 * MB);

	/* the guest and devices at once, while the host runs out of 2 MB pages */
	atomic_store(&left, 5);
	for (intptr_t i = 0; i < 4; i++)
		pthread_create(&t[i], NULL, guest, (void *)(i & 1));
	for (int i = 0; i < 4; i++)
		pthread_join(t[i], NULL);
	for (uint64_t gpa = 0; gpa < 32 * MB; gpa += 4096)
		CHECK(*(uint32_t *)(low + gpa) == 4);
	uint64_t sum = 0;
	for (int i = 0; i < atomic_load(&nmaps); i++) {
		sum += maps[i].gpa < 32 * MB ? maps[i].size : 0;
		for (int k = 0; k < i; k++)
			CHECK(maps[i].gpa + maps[i].size <= maps[k].gpa || maps[k].gpa + maps[k].size <= maps[i].gpa);
		CHECK(maps[i].hva == (maps[i].gpa < 32 * MB ? low + maps[i].gpa : high + (maps[i].gpa - (4ull << 30))));
	}
	CHECK(sum == 32 * MB);
	CHECK(vmm_mem_file(0, low, 4096, -1, 0) != 0);
	for (int i = 0; i < 2; i++) {
		int status;

		if (fork() == 0) {
			setenv(i == 0 ? "UVM_VMM_MEM_CHECK" : "NOTHING_THERE", "1", 1);
			execv(argv[0], argv);
		}
		CHECK(wait(&status) > 0 && status == 0);
	}
	return 0;
}

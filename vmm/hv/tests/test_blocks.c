/* vmm/vmm_mem.c with UVM_VMM_MEM: each 2 MB block is made once, at its first use, where it belongs, and keeps what a loader wrote. */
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
#define CLOCK_UPTIME_RAW 0
#define clock_gettime_nsec_np(c) 0ull
#define mincore(a, b, c) mincore(a, b, (unsigned char *)(c))
#include "../src/lib/vmm/vmm_mem.c"

#define MB (1ull << 20)
#define LIST "/tmp/test_blocks.list"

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
mach_vm_allocate(int task, mach_vm_address_t *at, uint64_t size, int flags)
{
	(void)task;
	CHECK(size == 2 * MB && *at % (2 * MB) == 0 && flags == (VM_FLAGS_OVERWRITE | VM_FLAGS_SUPERPAGE_SIZE_2MB));
	if (atomic_fetch_sub(&left, 1) <= 0)
		return 3;
	atomic_fetch_add(&taken, 1);
	CHECK(mmap((void *)*at, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == (void *)*at);
	return 0;
}

/* A second mapping here is the first one; two threads may have one each. */
static __thread uint64_t entry_of;

int
mach_make_memory_entry_64(int task, mach_vm_size_t *size, uint64_t offset, int protection, mach_port_t *entry, mach_port_t parent)
{
	(void)task;
	CHECK(*size == 2 * MB && offset % (2 * MB) == 0 && protection == VM_PROT_ALL && parent == MACH_PORT_NULL);
	entry_of = offset;
	*entry = 5;
	return 0;
}

int
mach_vm_map(int task, mach_vm_address_t *at, uint64_t size, uint64_t mask, int flags, mach_port_t entry, uint64_t offset, int copy, int now, int most, int inherit)
{
	(void)task;
	if (entry == 6) {
		CHECK(size == 2 * MB && flags == VM_FLAGS_OVERWRITE && offset == 0 && !copy && now == 3 && most == 7 && inherit == 2);
		CHECK(mmap((void *)*at, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == (void *)*at);
		if (leftover)
			((uint8_t *)*at)[size - 1] = 1;
		return 0;
	}
	CHECK(size == 2 * MB && mask == 0 && flags == VM_FLAGS_ANYWHERE && entry == 5 && offset == 0 && !copy && now == 3 && most == 7 && inherit == 2);
	*at = entry_of;
	return 0;
}

int mach_port_deallocate(int task, mach_port_t entry) { (void)task; CHECK(entry == 5 || entry == 6); return 0; }
int mach_vm_deallocate(int task, mach_vm_address_t at, uint64_t size) { (void)task; CHECK(at == entry_of && size == 2 * MB); return 0; }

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
	bool large = getenv("UVM_VMM_MEM") != NULL;
	uint64_t shift = large ? 0 : MB;
	pthread_t t[4];
	uint64_t top = (4ull << 30) + shift, wanted[] = { top + 6 * MB, 6 * MB, top, top + 2 * MB };
	bool listed = getenv("LISTED") != NULL;

	setenv("UVM_VMM_MEM_LIST", LIST, 1);
	if (!listed)
		unlink(LIST);
	if (!large)
		setenv("UVM_VMM_MEM", "blocks", 1);
	vmm_mem_init();
	low = vmm_mem_alloc(0, 32 * MB);
	high = vmm_mem_alloc(4ull << 30, 9 * MB);
	/* What isn't in a block is there from the start. */
	int before = atomic_load(&nmaps);
	CHECK(before == (large ? 1 : 3));
	memset(low + 5 * MB, 0xa5, 4 * MB);
	vmm_mem_use(5 * MB, 4 * MB, false);
	CHECK(taken == 0);

	if (listed) {
		/* the blocks of the start before come by themselves after the guest's first use of memory */
		vmm_mem_use(1ull << 40, 1, true);
		while (atomic_load(&taken) < 3 || atomic_load(&nmaps) < before + 3)
			usleep(1000);
		usleep(20000);
		CHECK(atomic_load(&nmaps) == before + 3);
		for (int i = 0; i < 4; i++)
			CHECK(atomic_load(i == 1 ? &rams[0].made[2] : &rams[1].made[(wanted[i] - top) / (2 * MB)]) == (i != 1));
		unlink(LIST);
		return 0;
	}
	if (getenv("UVM_VMM_MEM_CHECK") != NULL) {
		vmm_mem_use(shift + 6 * MB, 1, true);
		CHECK(atomic_load(&checked) == 1 && atomic_load(&not_empty) == 0);
		leftover = true;
		vmm_mem_use(shift + 10 * MB, 1, true);
		CHECK(atomic_load(&checked) == 2 && atomic_load(&not_empty) == 1);
		return 0;
	}
	if (getenv("UVM_VMM_MEM_REST") != NULL) {
		vmm_mem_use(1ull << 40, 1, true);
		while (atomic_load(&taken) < (int)rams[1].blocks)
			usleep(1000);
		usleep(20000);
		CHECK(atomic_load(&nmaps) == before + (int)rams[1].blocks);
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
	CHECK(taken == (large ? 3 : 4));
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
	if (!large && getenv("UVM_VMM_MEM_KEEPER") == NULL) {
		FILE *f = fopen(LIST, "r");
		unsigned long long first;
		CHECK(f != NULL && fscanf(f, "%llx", &first) == 1 && first == shift + 6 * MB);
		fclose(f);
		CHECK((f = fopen(LIST, "w")) != NULL);
		for (int i = 0; i < 4; i++)
			fprintf(f, "%llx\n", (unsigned long long)wanted[i]);
		fclose(f);
		if (fork() == 0) {
			setenv("LISTED", "1", 1);
			unsetenv("UVM_VMM_MEM");
			execv(argv[0], argv);
		}
		int status;
		CHECK(wait(&status) > 0 && status == 0);
		if (fork() == 0) {
			setenv("UVM_VMM_MEM_REST", "5", 1);
			unsetenv("UVM_VMM_MEM");
			execv(argv[0], argv);
		}
		CHECK(wait(&status) > 0 && status == 0);
		if (fork() == 0) {
			setenv("UVM_VMM_MEM_KEEPER", "1", 1);
			setenv("UVM_VMM_MEM_CHECK", "1", 1);
			unsetenv("UVM_VMM_MEM");
			execv(argv[0], argv);
		}
		CHECK(wait(&status) > 0 && status == 0);
		if (fork() == 0) {
			setenv("UVM_VMM_MEM_KEEPER", "1", 1);
			unsetenv("UVM_VMM_MEM");
			execv(argv[0], argv);
		}
		CHECK(wait(&status) > 0 && status == 0);
		setenv("UVM_VMM_MEM", "large", 1);
		execv(argv[0], argv);
	}
	return 0;
}

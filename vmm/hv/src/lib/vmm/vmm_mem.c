/*-
 * Copyright (c) 2011 NetApp, Inc.
 * Copyright (c) 2015 xhyve developers
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY NETAPP, INC ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL NETAPP, INC OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 * $FreeBSD$
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_mem.h>

#define LARGE_PAGE ((size_t)2 << 20)
#define LOADED (128u << 20)

#define EVERYTHING (HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC)

#ifdef __linux__
void uvm_kvm_memory(void *object, size_t size);
#else
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <xhyve/vmm/vmm_keeper.h>
#endif

/*
 * UVM_VMM_MEM=blocks|large: guest memory comes from 2 MB pages of the host, each made at the first use of anything in it.
 * macOS enters a whole one into the guest's tables at one exit, where plain memory takes an exit for each 4 KB. With "blocks"
 * they lie 1 MB off in the guest's memory, so that it takes 512 small entries for one; with "large" it takes one large entry.
 * hv_vm_map takes such a page only whole and lined up, so it gets a second mapping of it that doesn't look like one.
 * That memory is wired on the host: for hosts that are VMs themselves, where an exit costs 0.1 ms.
 * UVM_VMM_MEM_LIST=FILE: a start uses the same blocks each time. If FILE isn't there, their guest addresses are written to it as they
 * are made. If it is, two threads make them ahead of the guest, in that order, but for LOADED: loaders write there.
 * UVM_VMM_MEM_REST=MS: so long after the start, a thread makes all the others, from the top of each part of memory down, as the guest
 * uses them. The longer the host runs, the fewer 2 MB pages it has to give.
 * UVM_VMM_MEM_KEEPER=1: the pages come from uvm-mem (keeper/), which took them earlier; this process looks for none itself.
 * UVM_VMM_MEM_CHECK=1, a test: each of those is looked through for what another VM left there.
 */
static struct ram {
	uint8_t *object;
	uint64_t gpa, first;	/* first: where the first block begins, from gpa on */
	size_t blocks;
	atomic_uchar *made;
} rams[2];
static int nrams;
static atomic_bool running;
static atomic_uint made, plain;
static atomic_bool none_left;	/* The host has no 2 MB page any more. To look for one takes it most of a second. */
static atomic_ullong spent;
static bool keeper, check;
static atomic_uint checked, not_empty;
static FILE *listing;
static uint64_t *ahead;
static size_t nahead;
static atomic_size_t next_ahead;
static enum { MEM_PLAIN, MEM_BLOCKS, MEM_LARGE } kind;

int
vmm_mem_init(void)
{
	const char *mem = getenv("UVM_VMM_MEM");

	if (mem != NULL && strcmp(mem, "blocks") == 0)
		kind = MEM_BLOCKS;
	else if (mem != NULL && strcmp(mem, "large") == 0)
		kind = MEM_LARGE;
	keeper = getenv("UVM_VMM_MEM_KEEPER") != NULL;
	check = getenv("UVM_VMM_MEM_CHECK") != NULL;
	return (0);
}

static void *
make_ahead(void *unused)
{
	size_t i;

	(void)unused;
	while ((i = atomic_fetch_add(&next_ahead, 1)) < nahead)
		vmm_mem_use(ahead[i], 1, true);
	return NULL;
}

static void *
make_rest(void *after)
{
	usleep((useconds_t)(uintptr_t)after * 1000);
	for (int i = 0; i < nrams; i++)
		for (size_t n = rams[i].blocks; n-- > 0 && !atomic_load(&none_left);)
			if (rams[i].gpa + rams[i].first + n * LARGE_PAGE >= LOADED)
				vmm_mem_use(rams[i].gpa + rams[i].first + n * LARGE_PAGE, 1, true);
	fprintf(stderr, "uvm-vmm: %u blocks of memory made, %u not\n", atomic_load(&made), atomic_load(&plain));
	return NULL;
}

static void
read_list(void)
{
	const char *name = getenv("UVM_VMM_MEM_LIST");
	FILE *f;
	char line[32];

	if (name == NULL)
		return;
	if ((f = fopen(name, "r")) == NULL) {
		if ((listing = fopen(name, "w")) == NULL)
			perror(name);
		else
			setvbuf(listing, NULL, _IOLBF, 0);
		return;
	}
	if ((ahead = calloc(4096, sizeof(*ahead))) == NULL)
		xhyve_abort("no memory\n");
	while (nahead < 4096 && fgets(line, sizeof(line), f) != NULL)
		if ((ahead[nahead] = strtoull(line, NULL, 16)) >= LOADED)
			nahead++;
	fclose(f);
}

static void
start_ahead(void)
{
	const char *rest = getenv("UVM_VMM_MEM_REST");
	pthread_t t;

	read_list();
	for (int i = 0; i < 2 && nahead != 0; i++)
		if (pthread_create(&t, NULL, make_ahead, NULL) == 0)
			pthread_detach(t);
	if (rest != NULL && pthread_create(&t, NULL, make_rest, (void *)(uintptr_t)strtoul(rest, NULL, 10)) == 0)
		pthread_detach(t);
}

#ifndef __linux__
static kern_return_t
map_block(uint8_t *hva, uint64_t gpa, bool marked, hv_return_t *mapped)
{
	mach_vm_address_t second = 0;
	mach_vm_size_t size = LARGE_PAGE;
	mach_port_t entry = MACH_PORT_NULL;
	kern_return_t kr = KERN_SUCCESS;

	if (!marked) {
		*mapped = hv_vm_map(hva, gpa, LARGE_PAGE, EVERYTHING);
		return KERN_SUCCESS;
	}
	if (mprotect(hva, LARGE_PAGE, PROT_READ | PROT_WRITE | PROT_EXEC) != 0)
		return KERN_PROTECTION_FAILURE;
	kr = mach_make_memory_entry_64(mach_task_self(), &size, (mach_vm_address_t)hva, VM_PROT_ALL, &entry, MACH_PORT_NULL);
	if (kr == KERN_SUCCESS && size != LARGE_PAGE)
		kr = KERN_INVALID_ARGUMENT;
	if (kr == KERN_SUCCESS)
		kr = mach_vm_map(mach_task_self(), &second, LARGE_PAGE, 0, VM_FLAGS_ANYWHERE, entry, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_ALL, VM_INHERIT_NONE);
	if (kr == KERN_SUCCESS) {
		*mapped = hv_vm_map((void *)second, gpa, LARGE_PAGE, EVERYTHING);
		mach_vm_deallocate(mach_task_self(), second, LARGE_PAGE);
	}
	if (entry != MACH_PORT_NULL)
		mach_port_deallocate(mach_task_self(), entry);
	return kr;
}

/* A block from the keeper is another process's memory, so it doesn't look like a large page here. */
static kern_return_t
kept_block(uint8_t *hva)
{
	mach_vm_address_t at = (mach_vm_address_t)hva;
	mach_port_t entry = vmm_keeper_block();
	kern_return_t kr;

	if (entry == MACH_PORT_NULL)
		return KERN_FAILURE;
	kr = mach_vm_map(mach_task_self(), &at, LARGE_PAGE, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, entry, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_ALL, VM_INHERIT_NONE);
	mach_port_deallocate(mach_task_self(), entry);
	if (kr == KERN_SUCCESS && check) {
		const uint64_t *word = (const uint64_t *)(const void *)hva;
		size_t i = 0;

		while (i < LARGE_PAGE / 8 && word[i] == 0)
			i++;
		unsigned bad = i < LARGE_PAGE / 8 ? atomic_fetch_add(&not_empty, 1) + 1 : atomic_load(&not_empty);
		fprintf(stderr, "uvm-vmm: %u blocks looked through, %u not empty\n", atomic_fetch_add(&checked, 1) + 1, bad);
	}
	return kr;
}

static void
make_block(struct ram *r, size_t n)
{
	uint8_t *hva = r->object + r->first + n * LARGE_PAGE, *kept = NULL;
	mach_vm_address_t at = (mach_vm_address_t)hva;
	char used[LARGE_PAGE / 4096];

	if (mincore(hva, LARGE_PAGE, used) != 0)
		xhyve_abort("mincore of guest memory failed\n");
	for (size_t i = 0; i < sizeof(used) && kept == NULL; i++)
		if (used[i] != 0) {
			if ((kept = malloc(LARGE_PAGE)) == NULL)
				xhyve_abort("no memory\n");
			memcpy(kept, hva, LARGE_PAGE);
		}
	for (int large = !atomic_load(&none_left); ; large = 0) {
		kern_return_t got = KERN_SUCCESS;
		hv_return_t mapped = HV_SUCCESS;
		uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);

		if (large && keeper)
			got = kept_block(hva);
		else if (large)
			got = mach_vm_allocate(mach_task_self(), &at, LARGE_PAGE, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
		else if (mmap(hva, LARGE_PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) != hva)
			xhyve_abort("guest memory is gone\n");
		if (got == KERN_SUCCESS && kept != NULL)
			memcpy(hva, kept, LARGE_PAGE);
		if (got == KERN_SUCCESS)
			got = map_block(hva, r->gpa + r->first + n * LARGE_PAGE, large && !keeper, &mapped);
		if (got == KERN_SUCCESS && mapped == HV_SUCCESS) {
			unsigned all = atomic_fetch_add(large ? &made : &plain, 1) + 1;
			unsigned long long ns = atomic_fetch_add(&spent, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began);

			if (all % 128 == 0)
				fprintf(stderr, "uvm-vmm: %u blocks of memory %s, %llu ms\n", all, large ? "made" : "in small pages", ns / 1000000);
			break;
		}
		if (!large)
			xhyve_abort("hv_vm_map of guest memory failed: 0x%x\n", (unsigned)mapped);
		if (!atomic_exchange(&none_left, true))
			fprintf(stderr, "uvm-vmm: no 2 MB page after %u (%d, 0x%x; %llu ms), plain memory instead\n", atomic_load(&made), got, (unsigned)mapped,
			    (unsigned long long)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1000000);
	}
	free(kept);
}

static void
use_block(struct ram *r, size_t n)
{
	static pthread_mutex_t locks[16] = { [0 ... 15] = PTHREAD_MUTEX_INITIALIZER };

	if (atomic_load(&r->made[n]))
		return;
	pthread_mutex_lock(&locks[n % 16]);
	if (!atomic_load(&r->made[n])) {
		make_block(r, n);
		if (listing != NULL)
			fprintf(listing, "%llx\n", (unsigned long long)(r->gpa + r->first + n * LARGE_PAGE));
		atomic_store(&r->made[n], 1);
	}
	pthread_mutex_unlock(&locks[n % 16]);
}
#endif

/* The guest (or a loader) or a device is about to use [gpa, gpa + len). What a loader wrote without this call is kept when its block is made. */
void
vmm_mem_use(uint64_t gpa, size_t len, bool guest)
{
#ifndef __linux__
	if (nrams == 0 || len == 0 || (!guest && (len > 32 * LARGE_PAGE || !atomic_load(&running))))
		return;
	if (guest && !atomic_exchange(&running, true))
		start_ahead();
	for (int i = 0; i < nrams; i++) {
		struct ram *r = &rams[i];
		uint64_t from = r->gpa + r->first, to = from + r->blocks * LARGE_PAGE;

		if (gpa + len <= from || gpa >= to)
			continue;
		for (size_t n = gpa <= from ? 0 : (gpa - from) / LARGE_PAGE;
		    n < r->blocks && from + n * LARGE_PAGE < gpa + len; n++)
			use_block(r, n);
	}
#else
	(void)gpa; (void)len; (void)guest;
#endif
}

void *
vmm_mem_alloc(uint64_t gpa, size_t size)
{
	uint8_t *all, *object;
	size_t whole = size + LARGE_PAGE, before, shift = kind == MEM_BLOCKS ? LARGE_PAGE / 2 : 0;
	bool blocks = kind != MEM_PLAIN && gpa % (4ull << 30) == 0 && size >= 2 * LARGE_PAGE && nrams < 2;

	all = mmap(NULL, whole, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
	if (all == MAP_FAILED)
		xhyve_abort("vmm_mem_alloc failed\n");
	/* A large page can only back guest memory that lies the same way in it on both sides. */
	before = getenv("UVM_VMM_MEM_UNALIGNED") != NULL && !blocks ? 0 :
	    (size_t)(gpa - (blocks ? shift : 0) - (uintptr_t)all) & (LARGE_PAGE - 1);
	object = all + before;
	if (before != 0)
		munmap(all, before);
	if (whole - before - size != 0)
		munmap(object + size, whole - before - size);
#ifdef __linux__
	uvm_kvm_memory(object, size);
#else
	if (blocks) {
		struct ram *r = &rams[nrams];
		size_t end;

		*r = (struct ram){ .object = object, .gpa = gpa, .first = shift, .blocks = (size - shift) / LARGE_PAGE };
		if ((r->made = calloc(r->blocks, 1)) == NULL)
			xhyve_abort("no memory\n");
		end = r->first + r->blocks * LARGE_PAGE;
		if ((shift != 0 && hv_vm_map(object, gpa, shift, EVERYTHING)) ||
		    (end != size && hv_vm_map(object + end, gpa + end, size - end, EVERYTHING)))
			xhyve_abort("hv_vm_map failed\n");
		nrams++;
		return object;
	}
#endif

	if (hv_vm_map(object, gpa, size, EVERYTHING))
		xhyve_abort("hv_vm_map failed\n");

	return object;
}

/* Guest memory at GPA, now at OBJECT, comes from FD instead, privately. Nonzero: it's as before. */
int
vmm_mem_file(uint64_t gpa, void *object, size_t size, int fd, off_t offset)
{
	if (nrams != 0)
		return (-1);
	if (mmap(object, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, offset) == MAP_FAILED)
		return (-1);
#ifndef __linux__
	/* The guest's mapping still has the memory from before. */
	if (hv_vm_unmap(gpa, size) || hv_vm_map(object, gpa, size, EVERYTHING))
		xhyve_abort("the guest's memory can't come from the file\n");
#else
	(void)gpa;
#endif
	return (0);
}

void
vmm_mem_free(uint64_t gpa, size_t size, void *object)
{
	hv_vm_unmap(gpa, size);
	munmap(object, size);
}

void
vmm_mem_protect(uint64_t gpa, size_t size) {
	hv_vm_protect(gpa, size, 0);
}

void
vmm_mem_unprotect(uint64_t gpa, size_t size) {
	hv_vm_protect(gpa, size, (HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
}

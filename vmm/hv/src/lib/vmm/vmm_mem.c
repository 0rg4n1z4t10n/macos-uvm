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
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_mem.h>

#define LARGE_PAGE ((size_t)2 << 20)
#define SMALL_PAGE ((size_t)4096)

#define EVERYTHING (HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC)

#ifdef __linux__
void uvm_kvm_memory(void *object, size_t size);
#else
#include <mach/mach.h>
#include <mach/mach_vm.h>
#endif

/*
 * UVM_VMM_MEM=blocks|large: guest memory comes from 2 MB pages of the host, each made at the first use of anything in it.
 * macOS enters the whole mapping of such a page into the guest's tables at one exit, where plain memory takes an exit for each 4 KB:
 * as one large entry with "large". With "blocks" one of its 512 small pages (odd) isn't executable, which makes two mappings of it, and
 * those become small entries. The guest seldom runs code there; when it does, another page takes its place.
 * That memory is wired on the host: for hosts that are VMs themselves, where an exit costs 0.1 ms.
 * UVM_VMM_MEM_LIST=FILE: a start uses the same blocks each time. If FILE isn't there, their guest addresses are written to it as they
 * are made. If it is, two threads make them ahead of the guest, in that order, but for the first 128 MB: loaders write there.
 */
static struct ram {
	uint8_t *object;
	uint64_t gpa;
	size_t blocks;
	atomic_uchar *made;
	uint16_t *odd;
} rams[2];
static int nrams;
static atomic_bool running;
static atomic_uint made, plain;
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

static void
start_ahead(void)
{
	const char *name = getenv("UVM_VMM_MEM_LIST");
	pthread_t t;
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
		if ((ahead[nahead] = strtoull(line, NULL, 16)) >= 128 << 20)
			nahead++;
	fclose(f);
	for (int i = 0; i < 2; i++)
		if (pthread_create(&t, NULL, make_ahead, NULL) == 0)
			pthread_detach(t);
}

#ifndef __linux__
static pthread_mutex_t mapping = PTHREAD_MUTEX_INITIALIZER, locks[16] = { [0 ... 15] = PTHREAD_MUTEX_INITIALIZER };

/* Whether it's a 2 MB page of the host. */
static bool
make_block(struct ram *r, size_t n)
{
	bool whole;
	uint8_t *hva = r->object + n * LARGE_PAGE, *kept = NULL;
	uint64_t gpa = r->gpa + n * LARGE_PAGE;
	mach_vm_address_t at = (mach_vm_address_t)hva;
	char used[LARGE_PAGE / SMALL_PAGE];

	if (mincore(hva, LARGE_PAGE, used) != 0)
		xhyve_abort("mincore of guest memory failed\n");
	for (size_t i = 0; i < sizeof(used) && kept == NULL; i++)
		if (used[i] != 0) {
			if ((kept = malloc(LARGE_PAGE)) == NULL)
				xhyve_abort("no memory\n");
			memcpy(kept, hva, LARGE_PAGE);
		}
	for (int large = 1; ; large = 0) {
		kern_return_t got = KERN_SUCCESS;
		hv_return_t mapped = HV_SUCCESS;

		if (large)
			got = mach_vm_allocate(mach_task_self(), &at, LARGE_PAGE, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
		else if (mmap(hva, LARGE_PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) != hva)
			xhyve_abort("guest memory is gone\n");
		if (got == KERN_SUCCESS && kept != NULL)
			memcpy(hva, kept, LARGE_PAGE);
		if (got == KERN_SUCCESS) {
			pthread_mutex_lock(&mapping);
			/* Until it is in two, nobody may use it: that would be a large entry. */
			mapped = hv_vm_map(hva, gpa, LARGE_PAGE, large && kind == MEM_BLOCKS ? 0 : EVERYTHING);
			if (mapped == HV_SUCCESS && large && kind == MEM_BLOCKS &&
			    (hv_vm_protect(gpa + LARGE_PAGE - SMALL_PAGE, SMALL_PAGE, HV_MEMORY_READ | HV_MEMORY_WRITE) != HV_SUCCESS ||
			    hv_vm_protect(gpa, LARGE_PAGE - SMALL_PAGE, EVERYTHING) != HV_SUCCESS)) {
				hv_vm_unmap(gpa, LARGE_PAGE);
				mapped = HV_ERROR;
			}
			pthread_mutex_unlock(&mapping);
		}
		if (got == KERN_SUCCESS && mapped == HV_SUCCESS) {
			atomic_fetch_add(large ? &made : &plain, 1);
			whole = large;
			break;
		}
		if (!large)
			xhyve_abort("hv_vm_map failed\n");
		if (atomic_load(&plain) == 0)
			fprintf(stderr, "uvm-vmm: no 2 MB page after %u (%d, 0x%x), plain memory instead\n", atomic_load(&made), got, (unsigned)mapped);
	}
	free(kept);
	return whole;
}

static void
use_block(struct ram *r, size_t n)
{
	if (atomic_load(&r->made[n]))
		return;
	pthread_mutex_lock(&locks[n % 16]);
	if (!atomic_load(&r->made[n])) {
		r->odd[n] = make_block(r, n) ? LARGE_PAGE / SMALL_PAGE - 1 : LARGE_PAGE / SMALL_PAGE;
		if (listing != NULL)
			fprintf(listing, "%llx\n", (unsigned long long)(r->gpa + n * LARGE_PAGE));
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
		uint64_t from = r->gpa, to = from + r->blocks * LARGE_PAGE;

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
	size_t whole = size + LARGE_PAGE, before;
	bool blocks = kind != MEM_PLAIN && gpa % (4ull << 30) == 0 && size >= 2 * LARGE_PAGE && nrams < 2;

	all = mmap(NULL, whole, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
	if (all == MAP_FAILED)
		xhyve_abort("vmm_mem_alloc failed\n");
	/* A large page can only back guest memory that lies the same way in it on both sides. */
	before = getenv("UVM_VMM_MEM_UNALIGNED") != NULL && !blocks ? 0 :
	    (size_t)(gpa - (uintptr_t)all) & (LARGE_PAGE - 1);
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

		*r = (struct ram){ .object = object, .gpa = gpa, .blocks = size / LARGE_PAGE };
		if ((r->made = calloc(r->blocks, 1)) == NULL || (r->odd = calloc(r->blocks, sizeof(*r->odd))) == NULL)
			xhyve_abort("no memory\n");
		end = r->blocks * LARGE_PAGE;
		if (end != size && hv_vm_map(object + end, gpa + end, size - end, EVERYTHING))
			xhyve_abort("hv_vm_map failed\n");
		nrams++;
		return object;
	}
#endif

	if (hv_vm_map(object, gpa, size, EVERYTHING))
		xhyve_abort("hv_vm_map failed\n");

	return object;
}

/* The guest runs code at gpa and may not yet. */
void
vmm_mem_run(uint64_t gpa)
{
#ifndef __linux__
	for (int i = 0; i < nrams && kind == MEM_BLOCKS; i++) {
		struct ram *r = &rams[i];
		size_t n = (gpa - r->gpa) / LARGE_PAGE, page = gpa % LARGE_PAGE / SMALL_PAGE;
		uint64_t block = r->gpa + n * LARGE_PAGE;

		if (gpa < r->gpa || n >= r->blocks || !atomic_load(&r->made[n]))
			continue;
		pthread_mutex_lock(&locks[n % 16]);
		if (page == r->odd[n]) {
			/* The next one first: the block never is whole again. */
			r->odd[n] = (page + 257) % (LARGE_PAGE / SMALL_PAGE);
			if (hv_vm_protect(block + r->odd[n] * SMALL_PAGE, SMALL_PAGE, HV_MEMORY_READ | HV_MEMORY_WRITE) ||
			    hv_vm_protect(block + page * SMALL_PAGE, SMALL_PAGE, EVERYTHING))
				xhyve_abort("hv_vm_protect failed\n");
		}
		pthread_mutex_unlock(&locks[n % 16]);
	}
#else
	(void)gpa;
#endif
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

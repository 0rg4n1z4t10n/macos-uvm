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
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_mem.h>

#define LARGE_PAGE ((size_t)2 << 20)

#define EVERYTHING (HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC)

#ifdef __linux__
void uvm_kvm_memory(void *object, size_t size);
#define vmm_keeper_there() false
#else
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <xhyve/vmm/vmm_keeper.h>
#endif

/*
 * UVM_VMM_MEM_KEEPER=1: guest memory comes from uvm-mem (keeper/), which holds 2 MB pages of the host, each asked for at the first use of anything in it.
 * macOS enters a whole one into the guest's tables at one exit, where plain memory takes an exit for each 4 KB: for hosts that are VMs themselves,
 * where an exit costs 0.1 ms. They lie 1 MB off in the guest's memory, so that it takes 512 small entries for one. With one large entry each, GitHub's
 * Macs were lost. Without uvm-mem, or once it has nothing left, the rest is plain memory.
 * UVM_VMM_MEM_CHECK=1, a test: each page is looked through for what another VM left there.
 */
static struct ram {
	uint8_t *object;
	uint64_t gpa, first;	/* first: where the first block begins, from gpa on */
	size_t blocks;
	atomic_uchar *made;
} rams[2];
static int nrams;
static atomic_bool running;
static bool keeper, check;
static atomic_uint checked, not_empty;

int
vmm_mem_init(void)
{
	keeper = getenv("UVM_VMM_MEM_KEEPER") != NULL;
	check = getenv("UVM_VMM_MEM_CHECK") != NULL;
	return (0);
}

#ifndef __linux__
/* The keeper's page is another process's memory, so hv_vm_map doesn't see a large page, which it takes only lined up in the guest's memory too. */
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
	uint64_t gpa = r->gpa + r->first + n * LARGE_PAGE;
	char used[LARGE_PAGE / 4096];
	hv_return_t mapped;

	if (mincore(hva, LARGE_PAGE, used) != 0)
		xhyve_abort("mincore of guest memory failed\n");
	for (size_t i = 0; i < sizeof(used) && kept == NULL; i++)
		if (used[i] != 0) {
			if ((kept = malloc(LARGE_PAGE)) == NULL)
				xhyve_abort("no memory\n");
			memcpy(kept, hva, LARGE_PAGE);
		}
	for (bool plain = kept_block(hva) != KERN_SUCCESS; ; plain = true) {
		if (plain && mmap(hva, LARGE_PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) != hva)
			xhyve_abort("guest memory is gone\n");
		if (kept != NULL)
			memcpy(hva, kept, LARGE_PAGE);
		if ((mapped = hv_vm_map(hva, gpa, LARGE_PAGE, EVERYTHING)) == HV_SUCCESS)
			break;
		if (plain)
			xhyve_abort("hv_vm_map of guest memory failed: 0x%x\n", (unsigned)mapped);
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
	if (guest)
		atomic_store(&running, true);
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
	size_t whole = size + LARGE_PAGE, before, shift = LARGE_PAGE / 2;
	bool blocks = keeper && gpa % (4ull << 30) == 0 && size >= 2 * LARGE_PAGE && nrams < 2 && vmm_keeper_there();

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
		if (hv_vm_map(object, gpa, shift, EVERYTHING) ||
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

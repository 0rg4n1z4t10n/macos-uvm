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
#include <stdlib.h>
#include <sys/mman.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_mem.h>

#define LARGE_PAGE ((size_t)2 << 20)

#ifdef __linux__
void uvm_kvm_memory(void *object, size_t size);
#endif

int
vmm_mem_init(void)
{
	return (0);
}


void *
vmm_mem_alloc(uint64_t gpa, size_t size)
{
	uint8_t *all, *object;
	size_t whole = size + LARGE_PAGE, before;

	all = mmap(NULL, whole, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
	if (all == MAP_FAILED)
		xhyve_abort("vmm_mem_alloc failed\n");
	/* A large page can only back guest memory that lies the same way in it on both sides. */
	before = getenv("UVM_VMM_MEM_UNALIGNED") != NULL ? 0 : (size_t)(gpa - (uintptr_t)all) & (LARGE_PAGE - 1);
	object = all + before;
	if (before != 0)
		munmap(all, before);
	if (whole - before - size != 0)
		munmap(object + size, whole - before - size);
#ifdef __linux__
	uvm_kvm_memory(object, size);
#endif

	if (hv_vm_map(object, gpa, size,
		HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC))
	{
		xhyve_abort("hv_vm_map failed\n");
	}

	return object;
}

/* Guest memory at GPA, now at OBJECT, comes from FD instead, privately. Nonzero: it's as before. */
int
vmm_mem_file(uint64_t gpa, void *object, size_t size, int fd, off_t offset)
{
	if (mmap(object, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, offset) == MAP_FAILED)
		return (-1);
#ifndef __linux__
	/* The guest's mapping still has the memory from before. */
	if (hv_vm_unmap(gpa, size) || hv_vm_map(object, gpa, size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC))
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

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
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <mach/vm_statistics.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_mem.h>

int
vmm_mem_init(void)
{
	return (0);
}


#define	UVM_TOUCH_THREADS	4

struct uvm_touch {
	volatile char *base;
	size_t size;
};

static void *
uvm_touch_run(void *arg)
{
	struct uvm_touch *t = arg;
	size_t off;

	for (off = 0; off < t->size; off += 4096)
		t->base[off] = 0;
	return (NULL);
}

static void
uvm_touch(void *base, size_t size)
{
	struct uvm_touch t[UVM_TOUCH_THREADS];
	pthread_t tid[UVM_TOUCH_THREADS];
	size_t part = (size / UVM_TOUCH_THREADS) & ~4095ULL;
	int i;

	for (i = 0; i < UVM_TOUCH_THREADS; i++) {
		t[i].base = (char *) base + (size_t) i * part;
		t[i].size = i == UVM_TOUCH_THREADS - 1 ? size - (size_t) i * part : part;
		pthread_create(&tid[i], NULL, uvm_touch_run, &t[i]);
	}
	for (i = 0; i < UVM_TOUCH_THREADS; i++)
		pthread_join(tid[i], NULL);
}

/* UVM_VMM_SUPERPAGES=1: 2 MB host pages where the host has them, normal ones elsewhere. */
static void *
uvm_superpages(size_t size)
{
	const size_t sp = 2UL << 20;
	size_t off, got = 0;
	char *base;

	base = mmap(NULL, size + sp, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	if (base == MAP_FAILED)
		return (NULL);
	base = (char *) (((uintptr_t) base + sp - 1) & ~(sp - 1));
	for (off = 0; off + sp <= size; off += sp) {
		void *p = mmap(base + off, sp, PROT_READ | PROT_WRITE,
		    MAP_ANON | MAP_PRIVATE | MAP_FIXED, VM_FLAGS_SUPERPAGE_SIZE_2MB, 0);
		if (p == MAP_FAILED) {
			mmap(base + off, sp, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
			if (got == 0 && off > 0)
				break;
		} else
			got++;
	}
	fprintf(stderr, "uvm-vmm: %zu of %zu MB of guest memory in 2 MB pages\n", got * 2, size >> 20);
	return (base);
}

void *
vmm_mem_alloc(uint64_t gpa, size_t size)
{
	const char *e;
	void *object = NULL;

	if (size >= (64UL << 20) && (e = getenv("UVM_VMM_SUPERPAGES")) != NULL && *e == '1')
		object = uvm_superpages(size);
	if (object == NULL)
		object = valloc(size);

	if (!object) {
		xhyve_abort("vmm_mem_alloc failed\n");
	}

	/* UVM_VMM_TOUCH_MB=N: fault in the last N MB of each large segment before the guest starts */
	if (size >= (64UL << 20) && (e = getenv("UVM_VMM_TOUCH_MB")) != NULL) {
		size_t n = strtoul(e, NULL, 10) << 20;
		if (n > size)
			n = size;
		uvm_touch((char *) object + (size - n), n & ~4095UL);
	}

	if (hv_vm_map(object, gpa, size,
		HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC))
	{
		xhyve_abort("hv_vm_map failed\n");
	}

	return object;
}

void
vmm_mem_free(uint64_t gpa, size_t size, void *object)
{
	hv_vm_unmap(gpa, size);
	if (getenv("UVM_VMM_SUPERPAGES") == NULL)
		free(object);
}

void
vmm_mem_protect(uint64_t gpa, size_t size) {
	hv_vm_protect(gpa, size, 0);
}

void
vmm_mem_unprotect(uint64_t gpa, size_t size) {
	hv_vm_protect(gpa, size, (HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
}

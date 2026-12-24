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
#include <sys/mman.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/atomic.h>
#include <xhyve/vmm/vmm_mem.h>
#include <xhyve/uvm_time.h>
#include <xhyve/uvm_warm.h>
#include <xhyve/xhyve.h>

/*
 * UVM_VMM_MEM picks what backs guest RAM:
 *   plain      zero-fill memory, each page allocated at its first use (default)
 *   prefault   the same, and UVM_VMM_MEM_THREADS (2) background threads touch
 *              every page
 *   warm       the same, and UVM_VMM_MEM_THREADS (3) extra vCPUs use the pages
 *              first (uvm_warm.c), up to UVM_VMM_MEM_MB (1024)
 *   superpage  2 MB pages, as far as the host hands them out
 * Both go for the ranges the firmware and the kernel use first: the first and
 * the last HOT bytes of low memory, then high memory from its last HOT bytes on,
 * then the rest, and stop after UVM_VMM_MEM_MB (0: all; default 0 for prefault,
 * 1024 for superpage, which is allocated and zeroed before the VM starts and
 * keeps half of that for high memory when there is some).
 */
#define	MEM_MB		(1024ULL * 1024)
#define	HOT		(512 * MEM_MB)
#define	SUPERPAGE	(2 * MEM_MB)
#define	SUPER_CHUNK	(32 * MEM_MB)
#define	TOUCH_CHUNK	(2 * MEM_MB)
#define	ALL_ACCESS	(HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC)

static enum { MEM_PLAIN, MEM_PREFAULT, MEM_WARM, MEM_SUPERPAGE } mem_mode;
static uint64_t mem_budget;

struct mem_range_plan { uint64_t off, len; };

/* RAM segments in the order they were allocated: low memory, high memory. */
static struct { uint8_t *hva; uint64_t gpa, len; } ram[2];
static int nram;

static struct { uint8_t *hva; uint64_t len; } touch_plan[2 * 3];
static int ntouch;
static uint64_t touch_total;
static volatile u_long touch_next;
static volatile u_int touch_running;

int
vmm_mem_init(void)
{
	const char *mode = getenv("UVM_VMM_MEM"), *mb = getenv("UVM_VMM_MEM_MB");

	if (mode == NULL || *mode == '\0' || strcmp(mode, "plain") == 0)
		return (0);
	if (strcmp(mode, "prefault") == 0) {
		mem_mode = MEM_PREFAULT;
		mem_budget = 0;
	} else if (strcmp(mode, "warm") == 0) {
		mem_mode = MEM_WARM;
		mem_budget = 1024 * MEM_MB;
	} else if (strcmp(mode, "superpage") == 0) {
		mem_mode = MEM_SUPERPAGE;
		mem_budget = 1024 * MEM_MB;
	} else {
		fprintf(stderr, "uvm-vmm: UVM_VMM_MEM=%s is not plain, prefault, warm or superpage\n", mode);
		return (0);
	}
	if (mb != NULL && *mb != '\0')
		mem_budget = strtoull(mb, NULL, 10) * MEM_MB;
	if (mem_budget == 0)
		mem_budget = UINT64_MAX;
	return (0);
}

/* The ranges of one RAM segment, the ones used first at boot in front. */
static int
plan_ranges(uint64_t gpa, uint64_t size, struct mem_range_plan r[3])
{
	r[0].off = 0;
	if (gpa != 0 && size > HOT) {
		r[0].off = size - HOT;
		r[0].len = HOT;
		r[1].off = 0;
		r[1].len = size - HOT;
		return (2);
	}
	if (gpa != 0 || size <= 2 * HOT) {
		r[0].len = size;
		return (1);
	}
	r[0].len = HOT;
	r[1].off = size - HOT;
	r[1].len = HOT;
	r[2].off = HOT;
	r[2].len = size - 2 * HOT;
	return (3);
}

static double
elapsed_ms(uint64_t since)
{
	mach_timebase_info_data_t tb;

	mach_timebase_info(&tb);
	return ((double) (mach_absolute_time() - since) * tb.numer / tb.denom / 1e6);
}

static int
map_guest(void *hva, uint64_t gpa, uint64_t size)
{
	return (size == 0 || hv_vm_map(hva, gpa, size, ALL_ACCESS) == HV_SUCCESS);
}

/* Replace [hva, hva + SUPER_CHUNK) with 2 MB pages and map it. */
static int
super_chunk(uint8_t *hva, uint64_t gpa, const char **why)
{
	mach_vm_address_t addr = (mach_vm_address_t) hva;
	kern_return_t kr;

	kr = mach_vm_allocate(mach_task_self(), &addr, SUPER_CHUNK,
	    VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
	if (kr != KERN_SUCCESS)
		*why = mach_error_string(kr);
	else if (!map_guest(hva, gpa, SUPER_CHUNK))
		*why = "hv_vm_map refused it";
	else
		return (1);
	if (mmap(hva, SUPER_CHUNK, PROT_READ | PROT_WRITE,
	    MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) != (void *) hva)
		xhyve_abort("no plain memory in place of 2 MB pages\n");
	return (0);
}

static void *
super_alloc(uint64_t gpa, uint64_t size)
{
	struct mem_range_plan plan[3];
	uint64_t off, start, end, done = 0, t0 = mach_absolute_time();
	uint64_t most = gpa == 0 && size >= 3072 * MEM_MB ? mem_budget / 2 : mem_budget;
	size_t nchunks = size / SUPER_CHUNK, i, run;
	const char *why = NULL;
	uint8_t *raw, *hva, *super;
	int p, n;

	raw = mmap(NULL, size + SUPERPAGE, PROT_READ | PROT_WRITE,
	    MAP_ANON | MAP_PRIVATE, -1, 0);
	super = calloc(nchunks + 1, 1);
	if (raw == MAP_FAILED || super == NULL)
		return (NULL);
	hva = (uint8_t *) roundup2((uintptr_t) raw, SUPERPAGE);

	n = plan_ranges(gpa, size, plan);
	for (p = 0; p < n && why == NULL; p++) {
		start = roundup2(plan[p].off, SUPER_CHUNK);
		end = plan[p].off + plan[p].len;
		for (off = start; off + SUPER_CHUNK <= end && why == NULL &&
		    done + SUPER_CHUNK <= most; off += SUPER_CHUNK) {
			if (!super_chunk(hva + off, gpa + off, &why))
				break;
			super[off / SUPER_CHUNK] = 1;
			done += SUPER_CHUNK;
		}
	}
	mem_budget -= done;
	for (i = run = 0; i <= nchunks; i++) {
		if (i < nchunks && !super[i])
			continue;
		off = run * SUPER_CHUNK;
		end = i < nchunks ? i * SUPER_CHUNK : size;
		if (!map_guest(hva + off, gpa + off, end - off))
			xhyve_abort("hv_vm_map failed\n");
		run = i + 1;
	}
	free(super);
	fprintf(stderr, "uvm-vmm: %llu of %llu MB at %#llx in 2 MB pages, %.1f ms%s%s\n",
	    (unsigned long long) (done / MEM_MB), (unsigned long long) (size / MEM_MB),
	    (unsigned long long) gpa, elapsed_ms(t0),
	    why != NULL ? "; the rest is plain: " : "", why != NULL ? why : "");
	return (hva);
}

void *
vmm_ram_alloc(uint64_t gpa, size_t size)
{
	void *hva;

	if (mem_mode == MEM_SUPERPAGE) {
		if ((hva = super_alloc(gpa, size)) == NULL)
			xhyve_abort("vmm_ram_alloc failed\n");
	} else
		hva = vmm_mem_alloc(gpa, size);
	if (nram < (int) nitems(ram)) {
		ram[nram].hva = hva;
		ram[nram].gpa = gpa;
		ram[nram].len = size;
		nram++;
	}
	return (hva);
}

void
vmm_ram_free(uint64_t gpa, size_t size, void *object)
{
	if (mem_mode == MEM_SUPERPAGE) {
		hv_vm_unmap(gpa, size);
		munmap(object, size);
	} else
		vmm_mem_free(gpa, size, object);
}

/*
 * A locked OR of nothing takes the write fault without changing what the guest
 * may be writing there at the same time.
 */
static inline void
touch_page(uint8_t *p)
{
	__asm__ __volatile__("lock; orb $0, %0" : "+m" (*p) : : "cc");
}

static void *
touch_thread(void *arg)
{
	uint64_t t0 = *(uint64_t *) arg, off, len, o;
	int i;

	pthread_setname_np("prefault");
	for (;;) {
		off = atomic_fetchadd_long(&touch_next, TOUCH_CHUNK);
		if (off >= touch_total)
			break;
		for (i = 0; off >= roundup2(touch_plan[i].len, TOUCH_CHUNK); i++)
			off -= roundup2(touch_plan[i].len, TOUCH_CHUNK);
		len = touch_plan[i].len - off;
		if (len > TOUCH_CHUNK)
			len = TOUCH_CHUNK;
		for (o = 0; o < len; o += XHYVE_PAGE_SIZE)
			touch_page(touch_plan[i].hva + off + o);
	}
	if (atomic_fetchadd_int(&touch_running, (u_int) -1) == 1 && uvm_timeline)
		uvm_time_event("prefault done, %llu MB in %.1f ms",
		    (unsigned long long) (touch_total / MEM_MB), elapsed_ms(t0));
	return (NULL);
}

static void
plan_touch(int seg, const struct mem_range_plan *r)
{
	uint64_t len = r->len, left = 0;

	if (mem_budget > touch_total)
		left = mem_budget - touch_total;
	if (len > left)
		len = left & ~(TOUCH_CHUNK - 1);
	if (len == 0)
		return;
	touch_plan[ntouch].hva = ram[seg].hva + r->off;
	touch_plan[ntouch].len = len;
	ntouch++;
	touch_total += roundup2(len, TOUCH_CHUNK);
}

/* All of guest RAM is allocated: start the background work on it. */
void
vmm_ram_ready(void)
{
	static uint64_t t0;
	struct mem_range_plan r[2][3];
	const char *s = getenv("UVM_VMM_MEM_THREADS");
	int n[2] = {0, 0}, i, seg, threads = s != NULL ? atoi(s) : 2;
	pthread_t t;

	if (mem_mode == MEM_WARM)
		uvm_warm_start(ram[0].len, nram > 1 ? ram[1].len : 0, mem_budget,
		    s != NULL ? atoi(s) : 3, guest_ncpus);
	if (mem_mode != MEM_PREFAULT)
		return;
	for (seg = 0; seg < nram; seg++)
		n[seg] = plan_ranges(ram[seg].gpa, ram[seg].len, r[seg]);
	for (i = 0; i < 2 && i < n[0]; i++)
		plan_touch(0, &r[0][i]);
	for (i = 0; i < n[1]; i++)
		plan_touch(1, &r[1][i]);
	if (n[0] > 2)
		plan_touch(0, &r[0][2]);

	if (threads < 1 || threads > 16)
		threads = 2;
	t0 = mach_absolute_time();
	touch_running = (u_int) threads;
	for (i = 0; i < threads; i++) {
		if (pthread_create(&t, NULL, touch_thread, &t0) != 0)
			atomic_fetchadd_int(&touch_running, (u_int) -1);
		else
			pthread_detach(t);
	}
}

void *
vmm_mem_alloc(uint64_t gpa, size_t size)
{
	void *object;

	object = valloc(size);

	if (!object) {
		xhyve_abort("vmm_mem_alloc failed\n");
	}

	if (hv_vm_map(object, gpa, size,
		ALL_ACCESS))
	{
		xhyve_abort("hv_vm_map failed\n");
	}

	return object;
}

void
vmm_mem_free(uint64_t gpa, size_t size, void *object)
{
	hv_vm_unmap(gpa, size);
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

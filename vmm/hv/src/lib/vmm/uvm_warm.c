#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xhyve/uvm_warm.h>

/*
 * The host maps a page of guest RAM when a vCPU first uses it, one stop of the
 * VM per 4 KB page, and touching the memory on the host beforehand doesn't
 * change that. So extra vCPUs, which the guest knows nothing of, use the pages
 * first while the guest's own boot processor is still busy: they OR 0 into
 * every page, which changes nothing. They run in 64-bit mode on a page of code
 * and tables mapped far above guest RAM, for the guest read-only.
 */
#define	PAGE		4096ULL
#define	MB		(1024ULL * 1024)
#define	GB		(1024 * MB)
#define	CHUNK		(256 * 1024ULL)
#define	HELPER_GPA	(48 * GB)	/* below 2^36: a Mac that is a VM may have no more */
#define	MAX_RAM		(32 * GB)
#define	MAX_THREADS	8
#define	MAX_RANGES	8

/* VM-entry and VM-exit controls; the SDK's names for them differ by version. */
#define	ENTRY_64BIT_GUEST	(1u << 9)
#define	ENTRY_LOAD_EFER		(1u << 15)
#define	EXIT_64BIT_HOST		(1u << 9)
#define	EXIT_LOAD_EFER		(1u << 21)

static struct { uint64_t gpa, len; int down; } range[MAX_RANGES];
static int nranges, nthreads, reserve;
static uint64_t next_off, total;
static volatile int stop, running, failed, holding, release_ids;
static uint64_t started;

static double
ms_since(uint64_t t)
{
	mach_timebase_info_data_t tb;

	mach_timebase_info(&tb);
	return ((double) (mach_absolute_time() - t) * tb.numer / tb.denom / 1e6);
}

static int
need(const char *what, hv_return_t r)
{
	if (r == HV_SUCCESS)
		return (1);
	if (__sync_bool_compare_and_swap(&failed, 0, 1))
		fprintf(stderr, "uvm-vmm: memory warm-up: %s failed, 0x%x\n", what, (unsigned) r);
	return (0);
}

/* 0: PML4, 1: PDPT, 2...: page directories, the last one for HELPER_GPA; then the code. */
static int
helper_map(uint64_t top)
{
	static const uint8_t code[] = {
		0xf0, 0x80, 0x0f, 0x00,				/* 1: lock orb $0, (%rdi) */
		0x48, 0x81, 0xc7, 0x00, 0x10, 0x00, 0x00,	/* add $4096, %rdi */
		0x48, 0xff, 0xc9,				/* dec %rcx */
		0x75, 0xf0,					/* jnz 1b */
		0xf4						/* hlt */
	};
	const uint64_t link = 0x23, large = 0xe3;	/* present, writable, accessed (dirty, 2 MB) */
	uint64_t gbs = (top + GB - 1) / GB, g, i, *t;
	size_t size = (size_t) ((gbs + 4) * PAGE);
	uint8_t *p;

	p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	if (p == MAP_FAILED)
		return (0);
	t = (uint64_t *) (void *) p;
	t[0] = (HELPER_GPA + PAGE) | link;
	for (g = 0; g <= gbs; g++) {
		uint64_t at = g < gbs ? g : HELPER_GPA / GB;
		uint64_t *pd = t + (2 + g) * 512;

		t[512 + at] = (HELPER_GPA + (2 + g) * PAGE) | link;
		for (i = 0; i < 512; i++)
			pd[i] = (at * GB + i * 2 * MB) | large;
	}
	memcpy(p + (gbs + 3) * PAGE, code, sizeof(code));
	return (need("hv_vm_map", hv_vm_map(p, HELPER_GPA, size, HV_MEMORY_READ | HV_MEMORY_EXEC)));
}

static uint64_t
ctrl(hv_vmx_capability_t cap, uint64_t want)
{
	uint64_t c = 0;

	if (!need("hv_vmx_read_capability", hv_vmx_read_capability(cap, &c)))
		return (0);
	return ((want | (c & 0xffffffff)) & (c >> 32));
}

static int
helper_setup(hv_vcpuid_t v)
{
	static const struct { uint32_t sel, base, limit, ar; } seg[] = {
		{VMCS_GUEST_CS, VMCS_GUEST_CS_BASE, VMCS_GUEST_CS_LIMIT, VMCS_GUEST_CS_AR},
		{VMCS_GUEST_DS, VMCS_GUEST_DS_BASE, VMCS_GUEST_DS_LIMIT, VMCS_GUEST_DS_AR},
		{VMCS_GUEST_ES, VMCS_GUEST_ES_BASE, VMCS_GUEST_ES_LIMIT, VMCS_GUEST_ES_AR},
		{VMCS_GUEST_FS, VMCS_GUEST_FS_BASE, VMCS_GUEST_FS_LIMIT, VMCS_GUEST_FS_AR},
		{VMCS_GUEST_GS, VMCS_GUEST_GS_BASE, VMCS_GUEST_GS_LIMIT, VMCS_GUEST_GS_AR},
		{VMCS_GUEST_SS, VMCS_GUEST_SS_BASE, VMCS_GUEST_SS_LIMIT, VMCS_GUEST_SS_AR},
	};
	const struct { uint32_t field; uint64_t value; } set[] = {
		{VMCS_CTRL_PIN_BASED, ctrl(HV_VMX_CAP_PINBASED, PIN_BASED_INTR | PIN_BASED_NMI | PIN_BASED_VIRTUAL_NMI)},
		{VMCS_CTRL_CPU_BASED, ctrl(HV_VMX_CAP_PROCBASED, CPU_BASED_HLT | CPU_BASED_UNCOND_IO |
		    CPU_BASED_MSR_BITMAPS | CPU_BASED_TSC_OFFSET | CPU_BASED_SECONDARY_CTLS)},
		{VMCS_CTRL_CPU_BASED2, ctrl(HV_VMX_CAP_PROCBASED2, CPU_BASED2_EPT | CPU_BASED2_UNRESTRICTED | CPU_BASED2_VPID)},
		{VMCS_CTRL_VMENTRY_CONTROLS, ctrl(HV_VMX_CAP_ENTRY, ENTRY_64BIT_GUEST | ENTRY_LOAD_EFER)},
		{VMCS_CTRL_VMEXIT_CONTROLS, ctrl(HV_VMX_CAP_EXIT, EXIT_64BIT_HOST | EXIT_LOAD_EFER)},
		{VMCS_CTRL_EXC_BITMAP, 0xffffffff},
		{VMCS_CTRL_CR0_MASK, 0x60000000}, {VMCS_CTRL_CR0_SHADOW, 0},
		{VMCS_CTRL_CR4_MASK, 0}, {VMCS_CTRL_CR4_SHADOW, 0},
		{VMCS_GUEST_LDTR, 0}, {VMCS_GUEST_LDTR_BASE, 0}, {VMCS_GUEST_LDTR_LIMIT, 0}, {VMCS_GUEST_LDTR_AR, 0x10000},
		{VMCS_GUEST_TR, 0}, {VMCS_GUEST_TR_BASE, 0}, {VMCS_GUEST_TR_LIMIT, 0x67}, {VMCS_GUEST_TR_AR, 0x8b},
		{VMCS_GUEST_GDTR_BASE, 0}, {VMCS_GUEST_GDTR_LIMIT, 0}, {VMCS_GUEST_IDTR_BASE, 0}, {VMCS_GUEST_IDTR_LIMIT, 0},
		{VMCS_GUEST_IA32_EFER, 0x500}, {VMCS_GUEST_CR3, HELPER_GPA},
		{VMCS_GUEST_CR4, 0x2020}, {VMCS_GUEST_CR0, 0x80000031},
	};
	size_t i;

	for (i = 0; i < sizeof(seg) / sizeof(seg[0]); i++)
		if (!need("a segment", hv_vmx_vcpu_write_vmcs(v, seg[i].sel, i == 0 ? 8 : 16) |
		    hv_vmx_vcpu_write_vmcs(v, seg[i].base, 0) |
		    hv_vmx_vcpu_write_vmcs(v, seg[i].limit, 0xffffffff) |
		    hv_vmx_vcpu_write_vmcs(v, seg[i].ar, i == 0 ? 0xa09b : 0xc093)))
			return (0);
	for (i = 0; i < sizeof(set) / sizeof(set[0]); i++)
		if (!need("the VMCS", hv_vmx_vcpu_write_vmcs(v, set[i].field, set[i].value)))
			return (0);
	return (need("RFLAGS", hv_vcpu_write_register(v, HV_X86_RFLAGS, 2)));
}

/* The next chunk of RAM to touch, 0 when all are taken. */
static uint64_t
next_chunk(uint64_t *gpa)
{
	uint64_t off = __sync_fetch_and_add(&next_off, CHUNK);
	int i;

	for (i = 0; i < nranges; off -= range[i++].len)
		if (off < range[i].len) {
			*gpa = range[i].down ? range[i].gpa + range[i].len - off - CHUNK : range[i].gpa + off;
			return (CHUNK);
		}
	return (0);
}

static void
explain(hv_vcpuid_t v)
{
	static const struct { const char *name; uint32_t field; } f[] = {
		{"instruction error", VMCS_RO_INSTR_ERROR}, {"exit reason", VMCS_RO_EXIT_REASON},
		{"qualification", VMCS_RO_EXIT_QUALIFIC}, {"entry", VMCS_CTRL_VMENTRY_CONTROLS},
		{"exit", VMCS_CTRL_VMEXIT_CONTROLS}, {"cpu", VMCS_CTRL_CPU_BASED}, {"cpu2", VMCS_CTRL_CPU_BASED2},
		{"efer", VMCS_GUEST_IA32_EFER}, {"cr0", VMCS_GUEST_CR0}, {"cr3", VMCS_GUEST_CR3}, {"cr4", VMCS_GUEST_CR4},
	};
	uint32_t a = 0x80000008, b, c = 0, d;
	uint64_t x;
	size_t i;

	__asm__ __volatile__("cpuid" : "+a" (a), "=b" (b), "+c" (c), "=d" (d));
	fprintf(stderr, "uvm-vmm: memory warm-up: physical addresses %u bits", a & 0xff);
	for (i = 0; i < sizeof(f) / sizeof(f[0]); i++) {
		x = ~0ULL;
		hv_vmx_vcpu_read_vmcs(v, f[i].field, &x);
		fprintf(stderr, ", %s %#llx", f[i].name, (unsigned long long) x);
	}
	fprintf(stderr, "\n");
}

static void
helper_run(hv_vcpuid_t v, uint64_t code)
{
	static int told;
	uint64_t gpa = 0, len, reason;

	while (!stop && !failed && (len = next_chunk(&gpa)) != 0) {
		if (!need("a register", hv_vcpu_write_register(v, HV_X86_RIP, code) |
		    hv_vcpu_write_register(v, HV_X86_RDI, gpa) |
		    hv_vcpu_write_register(v, HV_X86_RCX, len / PAGE)))
			return;
		do {
			if (!need("hv_vcpu_run", hv_vcpu_run(v))) {
				if (__sync_bool_compare_and_swap(&told, 0, 1))
					explain(v);
				return;
			}
			if (!need("the exit reason", hv_vmx_vcpu_read_vmcs(v, VMCS_RO_EXIT_REASON, &reason)))
				return;
			reason &= 0xffff;
		} while (reason == VMX_REASON_EPT_VIOLATION || reason == VMX_REASON_IRQ);
		if (reason != VMX_REASON_HLT) {
			if (__sync_bool_compare_and_swap(&failed, 0, 1))
				fprintf(stderr, "uvm-vmm: memory warm-up: unexpected exit %llu\n", (unsigned long long) reason);
			return;
		}
	}
}

/*
 * The guest's vCPUs must get the ids 0 to N - 1, so the first N threads only
 * hold those until every helper has its own.
 */
static void *
helper_thread(void *arg)
{
	uint64_t code = *(uint64_t *) arg;
	hv_vcpuid_t v = 0;
	int made;

	pthread_setname_np("warm-up");
	made = need("hv_vcpu_create", hv_vcpu_create(&v, HV_VCPU_DEFAULT));
	__sync_fetch_and_add(&holding, 1);
	while (!release_ids)
		usleep(50);
	if (made && (int) v >= reserve && helper_setup(v)) {
		pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
		helper_run(v, code);
	}
	if (made)
		hv_vcpu_destroy(v);
	if (__sync_sub_and_fetch(&running, 1) == 0)
		fprintf(stderr, "uvm-vmm: memory warm-up: %llu MB with %d vCPUs in %.0f ms%s\n",
		    (unsigned long long) ((next_off < total ? next_off : total) / MB), nthreads, ms_since(started),
		    stop ? ", stopped" : failed ? ", failed" : "");
	return (NULL);
}

static void
add_range(uint64_t gpa, uint64_t len, int down, uint64_t budget)
{
	if (len > budget - total)
		len = budget - total;
	len &= ~(CHUNK - 1);
	if (len == 0 || nranges == MAX_RANGES)
		return;
	range[nranges].gpa = gpa;
	range[nranges].len = len;
	range[nranges++].down = down;
	total += len;
}

static void
warm_stop(void)
{
	int i;

	stop = 1;
	for (i = 0; i < 2000 && running > 0; i++)
		usleep(1000);
}

/*
 * Low RAM is [0, low), high RAM starts at 4 GB. Firmware, boot.efi and the
 * kernel use the start and the end of low RAM first, the kernel then takes high
 * RAM from its end down.
 */
void
uvm_warm_start(uint64_t low, uint64_t high, uint64_t budget, int threads, int guest_cpus)
{
	static uint64_t code;
	const uint64_t hot = 256 * MB, top = high > 0 ? 4 * GB + high : low;
	pthread_t t;
	int i, n, late = 0;

	if (threads < 1 || threads > MAX_THREADS)
		threads = 3;
	if (top > MAX_RAM || low < 2 * hot) {
		fprintf(stderr, "uvm-vmm: no memory warm-up for this much RAM\n");
		return;
	}
	if (high > hot) {
		add_range(4 * GB + high - hot, hot, 1, budget);
		add_range(0, hot, 0, budget);
		add_range(low - hot, hot, 1, budget);
		add_range(4 * GB, high - hot, 1, budget);
	} else {
		add_range(0, hot, 0, budget);
		add_range(low - hot, hot, 1, budget);
		add_range(4 * GB, high, 1, budget);
	}
	add_range(hot, low - 2 * hot, 1, budget);
	started = mach_absolute_time();
	if (!helper_map(top))
		return;
	code = HELPER_GPA + ((top + GB - 1) / GB + 3) * PAGE;
	nthreads = threads;
	reserve = guest_cpus;
	n = running = guest_cpus + threads;
	for (i = 0; i < n; i++) {
		if (pthread_create(&t, NULL, helper_thread, &code) != 0) {
			failed = 1;
			__sync_fetch_and_add(&holding, 1);
			__sync_fetch_and_sub(&running, 1);
			continue;
		}
		pthread_detach(t);
	}
	while (holding < n)
		usleep(50);
	release_ids = 1;
	/* Only the helpers are left once the placeholders have gone. */
	while (running > threads && late++ < 20000)
		usleep(50);
	atexit(warm_stop);
}

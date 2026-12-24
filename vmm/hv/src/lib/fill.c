/*
 * Each page of guest memory costs an exit the first time the guest uses it, 0.12 ms or more on GitHub's Macs, one after
 * the other whoever asks. UVM_VMM_FILL gives the VMM a processor of its own, which the guest never hears of, that uses
 * each page once from a thread of low priority, so that the guest finds more of its memory there already, during the
 * boot and when a job fills memory afterwards. Nothing is wired or locked.
 *
 *   UVM_VMM_FILL=up|down    from the lowest or the highest address
 *   UVM_VMM_FILL=FILE       first the pages of FILE, "ADDRESS [PAGES]" per line in hexadecimal, as UVM_VMM_TOUCHED
 *                           writes them, in that order; then the rest from the lowest address
 *   UVM_VMM_FILL_QUIET=MS   wait until the guest has taken no new page for MS milliseconds before each batch (1;
 *                           0 never waits). KVM doesn't tell when the guest takes a page, so it never waits there
 *   UVM_VMM_FILL_AFTER=S    start S seconds after the VMM (0)
 *   UVM_VMM_FILL_BATCH=N    pages between two looks (64)
 *   UVM_VMM_FILL_MB=N       stop after N MB (all of memory): every page it uses stays in the host's memory
 *
 * Its code and page tables lie at FILL_GPA, above any guest memory and outside the guest's memory map. It runs in long
 * mode with 2 MB pages that map guest memory where it lies, and asks the VMM for each batch with an "out", after which
 * the VMM has put the first address in rdi and the number of pages in rcx. "lock orl $0" changes no memory, whoever else
 * writes to it at the same time.
 */

#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <xhyve/fill.h>
#include <xhyve/vmm/vmm.h>
#include <xhyve/vmm/vmm_api.h>

#define PAGE 4096ull
#define GB (1ull << 30)
#define FILL_GPA (1ull << 38)

extern const uint8_t fill_code[] __asm__("uvm_fill_code"), fill_code_end[] __asm__("uvm_fill_code_end");

__asm__(
"	.data\n"
"	.globl uvm_fill_code\n"
"	.globl uvm_fill_code_end\n"
"uvm_fill_code:\n"
"1:	outb	%al, $0xef\n"
"	testq	%rcx, %rcx\n"
"	jz	1b\n"
"2:	lock orl $0, (%rdi)\n"
"	addq	$4096, %rdi\n"
"	decq	%rcx\n"
"	jnz	2b\n"
"	jmp	1b\n"
"uvm_fill_code_end:\n"
"	.text\n"
);

static bool on, down;
static _Atomic uint64_t last_use;
static uint64_t quiet_ns, batch = 64, done, skipped, waited_ns, t_start, most = ~0ull;
static struct { uint64_t gpa, end; bool down; } *ranges;
static int nranges, current, room;
static uint64_t cursor;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t made = PTHREAD_COND_INITIALIZER;
static int state;

static uint64_t
now_ns(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ((uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec);
}

void
uvm_fill_saw(void)
{
	if (on)
		atomic_store_explicit(&last_use, now_ns(), memory_order_relaxed);
}

void
uvm_fill_skipped(void)
{
	skipped++;
}

bool
uvm_fill_next(uint64_t *gpa, uint64_t *pages)
{
	uint64_t left, n, t;

	while (quiet_ns != 0 && (t = now_ns()) - atomic_load_explicit(&last_use, memory_order_relaxed) < quiet_ns) {
		usleep((useconds_t)(quiet_ns / 2000 + 1));
		waited_ns += now_ns() - t;
	}
	for (;;) {
		if (current >= nranges || done >= most)
			return (false);
		if ((left = ranges[current].down ? cursor - ranges[current].gpa : ranges[current].end - cursor) != 0)
			break;
		if (++current < nranges)
			cursor = ranges[current].down ? ranges[current].end : ranges[current].gpa;
	}
	n = left / PAGE < batch ? left / PAGE : batch;
	if (n > most - done)
		n = most - done;
	if (ranges[current].down)
		cursor -= n * PAGE;
	*gpa = cursor;
	if (!ranges[current].down)
		cursor += n * PAGE;
	*pages = n;
	if ((done + n) >> 16 != done >> 16)
		fprintf(stderr, "uvm-vmm: fill: %llu pages after %.2f s, %.2f s of it waiting for the guest\n",
		    (unsigned long long)(done + n), (double)(now_ns() - t_start) / 1e9, (double)waited_ns / 1e9);
	done += n;
	return (true);
}

static uint64_t
tables(void)
{
	uint64_t top = xh_vm_get_highmem_size() != 0 ? 4 * GB + xh_vm_get_highmem_size() : xh_vm_get_lowmem_size(), ngb = (top + GB - 1) / GB, size = (3 + ngb) * PAGE + PAGE, *pml4, *pdpt, *pd;
	uint8_t *mem;

	if (top > FILL_GPA)
		return (0);
	mem = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (mem == MAP_FAILED)
		return (0);
	pml4 = (uint64_t *)mem;
	pdpt = (uint64_t *)(mem + PAGE);
	pml4[0] = (FILL_GPA + PAGE) | 3;
	for (uint64_t g = 0; g <= ngb; g++) {
		uint64_t at = g < ngb ? g * GB : FILL_GPA;

		pd = (uint64_t *)(mem + (2 + g) * PAGE);
		pdpt[at / GB] = (FILL_GPA + (2 + g) * PAGE) | 3;
		for (uint64_t i = 0; i < 512; i++)
			pd[i] = (at + i * (2ull << 20)) | 0x83;
	}
	memcpy(mem + size - PAGE, fill_code, (size_t)(fill_code_end - fill_code));
	if (hv_vm_map(mem, FILL_GPA, size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC) != HV_SUCCESS)
		return (0);
	return (size - PAGE);
}

static void *
fill_thread(void *arg)
{
	int vcpu = (int)(intptr_t)arg, error = 0;
	uint64_t code;
	double after = getenv("UVM_VMM_FILL_AFTER") != NULL ? atof(getenv("UVM_VMM_FILL_AFTER")) : 0;

	pthread_setname_np("vcpu:fill");
#ifdef __APPLE__
	pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
#else
	setpriority(PRIO_PROCESS, 0, 19);
#endif
	if ((code = tables()) == 0) {
		fprintf(stderr, "uvm-vmm: fill: no room for its tables\n");
		error = 1;
	} else {
		error = xh_vcpu_create(vcpu) || xh_vcpu_reset(vcpu) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_CR4, 0x20) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_CR3, FILL_GPA) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_EFER, 0x500) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_CR0, 0x80000031) ||
		    xh_vm_set_desc(vcpu, VM_REG_GUEST_CS, 0, 0xffffffff, 0xa09b) ||
		    xh_vm_set_desc(vcpu, VM_REG_GUEST_SS, 0, 0xffffffff, 0xc093) ||
		    xh_vm_set_desc(vcpu, VM_REG_GUEST_DS, 0, 0xffffffff, 0xc093) ||
		    xh_vm_set_desc(vcpu, VM_REG_GUEST_ES, 0, 0xffffffff, 0xc093) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_CS, 8) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_SS, 0x10) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_DS, 0x10) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_ES, 0x10) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_RFLAGS, 2) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_RCX, 0) ||
		    xh_vm_set_register(vcpu, VM_REG_GUEST_RIP, FILL_GPA + code);
		if (error)
			fprintf(stderr, "uvm-vmm: fill: its processor could not be set up\n");
	}
	pthread_mutex_lock(&lock);
	state = error ? -1 : 1;
	pthread_cond_broadcast(&made);
	pthread_mutex_unlock(&lock);
	if (error)
		return (NULL);
	if (after > 0)
		usleep((useconds_t)(after * 1e6));
	t_start = now_ns();
	fprintf(stderr, "uvm-vmm: fill: started, %s, %llu pages at a time\n", getenv("UVM_VMM_FILL"), (unsigned long long)batch);
	error = uvm_fill_run(vcpu);
	fprintf(stderr, "uvm-vmm: fill: %s, %llu pages in %.2f s, %.2f s of it waiting for the guest, %llu skipped\n",
	    error ? "stopped" : "done", (unsigned long long)done, (double)(now_ns() - t_start) / 1e9,
	    (double)waited_ns / 1e9, (unsigned long long)skipped);
	return (NULL);
}

static void
add(uint64_t gpa, uint64_t end, bool way)
{
	if (nranges == room) {
		room = room != 0 ? room * 2 : 64;
		ranges = realloc(ranges, (size_t)room * sizeof(*ranges));
		if (ranges == NULL)
			abort();
	}
	ranges[nranges].gpa = gpa, ranges[nranges].end = end, ranges[nranges++].down = way;
}

void
uvm_fill_start(int vcpu)
{
	const char *how = getenv("UVM_VMM_FILL"), *q = getenv("UVM_VMM_FILL_QUIET"), *b = getenv("UVM_VMM_FILL_BATCH");
	size_t low = xh_vm_get_lowmem_size(), high = xh_vm_get_highmem_size();
	pthread_t thr;

	if (how == NULL || *how == '\0' || strcmp(how, "0") == 0)
		return;
	if (vcpu >= VM_MAXCPU) {
		fprintf(stderr, "uvm-vmm: fill: no processor left for it\n");
		return;
	}
	down = strcmp(how, "down") == 0;
	quiet_ns = (uint64_t)((q != NULL ? atof(q) : 1) * 1e6);
	if (b != NULL && atoi(b) > 0)
		batch = (uint64_t)atoi(b);
	if (getenv("UVM_VMM_FILL_MB") != NULL && atoi(getenv("UVM_VMM_FILL_MB")) > 0)
		most = (uint64_t)atoi(getenv("UVM_VMM_FILL_MB")) * (1ull << 20) / PAGE;
	if (strcmp(how, "up") != 0 && !down && strcmp(how, "1") != 0) {
		FILE *f = fopen(how, "r");
		unsigned long long at, pages;
		char line[128];
		int got;

		if (f == NULL) {
			fprintf(stderr, "uvm-vmm: fill: %s: %s\n", how, strerror(errno));
			return;
		}
		while (fgets(line, sizeof(line), f) != NULL)
			if ((got = sscanf(line, "%llx %llx", &at, &pages)) >= 1) {
				at &= ~(PAGE - 1);
				pages = got == 2 ? pages : 1;
				if (!(at + pages * PAGE <= low || (at >= 4 * GB && at + pages * PAGE <= 4 * GB + high)))
					continue;
				add(at, at + pages * PAGE, false);
			}
		fclose(f);
	}
	if (down && high != 0)
		add(4 * GB, 4 * GB + high, true);
	add(0, low, down);
	if (!down && high != 0)
		add(4 * GB, 4 * GB + high, false);
	current = 0;
	cursor = ranges[0].down ? ranges[0].end : ranges[0].gpa;
	on = true;
	if (pthread_create(&thr, NULL, fill_thread, (void *)(intptr_t)vcpu) != 0) {
		on = false;
		return;
	}
	pthread_mutex_lock(&lock);
	while (state == 0)
		pthread_cond_wait(&made, &lock);
	pthread_mutex_unlock(&lock);
	if (state < 0)
		on = false;
}

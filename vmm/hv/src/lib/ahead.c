/*
 * Until macOS starts its other processors, about a second into the boot on a hosted Mac, they do nothing, while the first
 * one leaves the guest at each 4 KB page of memory that it uses for the first time. With a list of these pages the other
 * processors can use them first: same number of exits, but not one after the other.
 *
 *   UVM_VMM_TOUCHED=FILE  writes the address of each page to FILE, in the order in which the guest first uses them
 *   UVM_VMM_AHEAD=FILE    takes such a list, "ADDRESS [PAGES]" per line, in hexadecimal
 *   UVM_VMM_AHEAD_CPUS=N  only the first N of the other processors do it
 *
 * A processor gets there by the reset vector, like one that starts firmware, runs the code below from a small ROM and
 * goes through a reset before the guest gets it. "lock orl $0" changes no memory, whoever else writes to it.
 * Its page table has 1024 pages of 4 MB, one for each 4 MB of guest memory that the list has something in.
 */

#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xhyve/ahead.h>
#include <xhyve/firmware/bootrom.h>
#include <xhyve/vmm/vmm_api.h>

#define ROM 0xffff0000u
#define PAGE 4096u
#define AT_ONCE 8u		/* pages that a processor takes at a time */
#define MOST (0xe000u / 4)
#define REGION (4u << 20)
#define DONE_PORT 0xed

struct vars {
	volatile uint32_t next, count;
	volatile uint32_t stop[VM_MAXCPU];
};
_Static_assert(sizeof(struct vars) <= 0x180, "the descriptors come next");

extern const uint8_t code[] __asm__("uvm_ahead_code"), code_end[] __asm__("uvm_ahead_code_end");

/*
 * At 0xfffff200. 0xffff0000: the list, an address and pages - 1 in each entry. 0xffffe000: the page table.
 * 0xfffff000: struct vars. ebx: 4 * processor.
 */
#ifdef __x86_64__	/* elsewhere arm64/guest_code.py makes it */
__asm__(
"	.data\n"
"	.globl uvm_ahead_code\n"
"	.globl uvm_ahead_code_end\n"
"uvm_ahead_code:\n"
"	.code16\n"
"	lgdtl	%cs:0xf1a0\n"
"	movl	%cr0, %eax\n"
"	orl	$1, %eax\n"
"	movl	%eax, %cr0\n"
"	ljmpl	$8, $0xfffff240\n"
"	.org uvm_ahead_code + 0x40, 0x90\n"
"	.code32\n"
"	movw	$16, %ax\n"
"	movw	%ax, %ds\n"
"	movw	%ax, %es\n"
"	movw	%ax, %ss\n"
"	movl	$0xffffe000, %eax\n"
"	movl	%eax, %cr3\n"
"	movl	%cr4, %eax\n"
"	orl	$0x10, %eax\n"
"	movl	%eax, %cr4\n"
"	movl	%cr0, %eax\n"
"	orl	$0x80000000, %eax\n"
"	movl	%eax, %cr0\n"
"	jmp	1f\n"
"1:	movl	$1, %eax\n"
"	lock xaddl %eax, 0xfffff000\n"
"	cmpl	0xfffff004, %eax\n"
"	jae	3f\n"
"	movl	0xffff0000(,%eax,4), %edi\n"
"	movl	%edi, %ecx\n"
"	andl	$0xfff, %ecx\n"
"	andl	$0xfffff000, %edi\n"
"2:	cmpl	$0, 0xfffff008(%ebx)\n"
"	jne	3f\n"
"	lock orl $0, (%edi)\n"
"	incl	%esi\n"
"	addl	$4096, %edi\n"
"	decl	%ecx\n"
"	jns	2b\n"
"	jmp	1b\n"
"3:	movl	%esi, %eax\n"
"	outl	%eax, $0xed\n"
"	jmp	3b\n"
"	.code64\n"
"uvm_ahead_code_end:\n"
"	.text\n"
);
#endif

static uint8_t *rom;
static struct vars *vars;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ended = PTHREAD_COND_INITIALIZER;
static bool running[VM_MAXCPU];
static FILE *touched;

void
uvm_ahead_saw(uint64_t gpa)
{
	if (touched != NULL)
		fprintf(touched, "%llx\n", (unsigned long long)(gpa & ~(uint64_t)(PAGE - 1)));
}

#ifdef __linux__
/* KVM doesn't tell when the guest uses a page, but Linux shows which ones are there. */
static void *
watch(void *arg)
{
	size_t low = xh_vm_get_lowmem_size(), high = xh_vm_get_highmem_size(), n = (low + high) / PAGE;
	uint8_t *seen = calloc(n, 1), *now = malloc(n);

	(void)arg;
	while (seen != NULL && now != NULL) {
		if (mincore(xh_vm_map_gpa(0, low), low, now) != 0 ||
		    (high != 0 && mincore(xh_vm_map_gpa(1ull << 32, high), high, now + low / PAGE) != 0))
			break;
		for (size_t i = 0; i < n; i++)
			if ((now[i] & 1) != 0 && !seen[i]) {
				seen[i] = 1;
				uvm_ahead_saw(i < low / PAGE ? i * PAGE : (1ull << 32) + i * PAGE - low);
			}
		fflush(touched);
		usleep(500);
	}
	perror("uvm-vmm: UVM_VMM_TOUCHED");
	return (NULL);
}
#endif

/* Where the page table has this page; 0 if it's full. The last entry is the ROM's own. */
static uint32_t
place(uint32_t *table, uint64_t gpa)
{
	uint32_t entry = (uint32_t)(gpa & (0xffffffffu & ~(REGION - 1))) | (uint32_t)(gpa >> 32) << 13 | 0xe3, i;

	for (i = 1; i < 1023 && table[i] != entry && table[i] != 0; i++)
		;
	if (i < 1023)
		table[i] = entry;
	return (i < 1023 ? i * REGION + (uint32_t)(gpa % REGION) : 0);
}

static bool
in_memory(uint64_t gpa)
{
	return (gpa < xh_vm_get_lowmem_size() || (gpa >= 1ull << 32 && gpa - (1ull << 32) < xh_vm_get_highmem_size()));
}

static uint32_t
read_list(const char *path, uint32_t *list, uint32_t *table)
{
	unsigned long long gpa, pages;
	uint32_t n = 0, at;
	char line[80];
	FILE *f;

	if ((f = fopen(path, "r")) == NULL) {
		perror(path);
		return (0);
	}
	while (fgets(line, sizeof(line), f) != NULL) {
		int fields = sscanf(line, "%llx %llx", &gpa, &pages);

		if (fields < 1 || gpa % PAGE != 0)
			continue;
		for (pages = fields < 2 ? 1 : pages; pages != 0 && gpa < 1ull << 40 && in_memory(gpa); pages--, gpa += PAGE) {
			uint32_t last = n == 0 ? 0 : list[n - 1], more = last % PAGE + 1;

			if ((at = place(table, gpa)) == 0)
				continue;
			if (n != 0 && last - last % PAGE + (more - 1) * PAGE == at)
				continue;
			if (n != 0 && more < AT_ONCE && last - last % PAGE + more * PAGE == at)
				list[n - 1]++;
			else if (n < MOST)
				list[n++] = at;
			else
				goto full;
		}
	}
full:
	fclose(f);
	return (n);
}

/* On the first processor's thread, before the others exist. */
void
uvm_ahead_init(int processors)
{
	const char *list = getenv("UVM_VMM_AHEAD"), *to = getenv("UVM_VMM_TOUCHED");
	static const uint64_t gdt[] = { 0, 0x00cf9b000000ffffull, 0x00cf93000000ffffull };
	static const uint8_t reset[] = { 0xe9, 0x0d, 0xf2 };	/* jmp 0xf200 */
	uint32_t n;

	if (to != NULL && *to != '\0') {
		if ((touched = fopen(to, "w")) == NULL)
			perror(to);
#ifndef __linux__
		else
			setvbuf(touched, NULL, _IOLBF, 0);
#endif
#ifdef __linux__
		pthread_t t;
		if (touched != NULL && pthread_create(&t, NULL, watch, NULL) == 0)
			pthread_detach(t);
#endif
	}
	if (list == NULL || *list == '\0' || processors < 2 || bootrom() != NULL)
		return;
	if ((rom = bootrom_alloc(0x10000)) == NULL)
		return;
	vars = (struct vars *)(rom + 0xf000);
	if ((n = read_list(list, (uint32_t *)rom, (uint32_t *)(rom + 0xe000))) == 0) {
		rom = NULL;
		return;
	}
	vars->count = n;
	((uint32_t *)(rom + 0xe000))[1023] = 0xffc000e3;
	memcpy(rom + 0xf180, gdt, sizeof(gdt));
	memcpy(rom + 0xf1a0, &(struct { uint16_t limit; uint32_t base; } __attribute__((packed))){ sizeof(gdt) - 1, ROM + 0xf180 }, 6);
	memcpy(rom + 0xf200, code, (size_t)(code_end - code));
	memcpy(rom + 0xfff0, reset, sizeof(reset));
	if (getenv("UVM_VMM_AHEAD_CPUS") != NULL && atoi(getenv("UVM_VMM_AHEAD_CPUS")) + 1 < processors)
		processors = atoi(getenv("UVM_VMM_AHEAD_CPUS")) + 1;
	for (int i = 1; i < processors; i++)
		running[i] = true;
}

/* On the processor's own thread, right after its reset. Leaves it as another reset does. */
void
uvm_ahead_run(int vcpu)
{
	struct vm_exit e = { 0 };
	uint32_t pages = 0;
	int error;

	if (rom == NULL || !running[vcpu])
		return;
	if ((error = xh_vm_activate_cpu(vcpu)) == 0) {
		error = xh_vm_set_register(vcpu, VM_REG_GUEST_RBX, (uint64_t)vcpu * 4);
		if (error == 0)
			error = xh_vm_run(vcpu, &e);
		if (error == 0 && e.exitcode == VM_EXITCODE_INOUT && e.u.inout.port == DONE_PORT)
			pages = e.u.inout.eax;
		else
			fprintf(stderr, "uvm-vmm: ahead: processor %d: error %d, exit %d at 0x%llx\n", vcpu, error,
			    (int)e.exitcode, (unsigned long long)e.rip);
		xh_vm_deactivate_cpu(vcpu);
	}
	error = xh_vcpu_reset(vcpu);
	if (error != 0)
		abort();
	fprintf(stderr, "uvm-vmm: ahead: processor %d used %u pages, list %u of %u\n", vcpu, pages,
	    vars->next < vars->count ? vars->next : vars->count, vars->count);
	pthread_mutex_lock(&lock);
	running[vcpu] = false;
	pthread_cond_broadcast(&ended);
	pthread_mutex_unlock(&lock);
}

/* The guest starts the processor: returns once it's free. */
void
uvm_ahead_stop(int vcpu)
{
	if (rom == NULL)
		return;
	vars->stop[vcpu] = 1;
	pthread_mutex_lock(&lock);
	while (running[vcpu])
		pthread_cond_wait(&ended, &lock);
	pthread_mutex_unlock(&lock);
}

/* What a guest's first use of memory costs under KVM: fill [MB]. The smallest possible guest writes to each 4 KB page once, then again.
 * Rows: small or 2 MB pages behind it, new or already used by the host. The counterpart of vmm/tools/hvbench.c mem. */
#include <fcntl.h>
#include <linux/kvm.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <time.h>

#define RAM 0x10000000u
#define TRY(x) do { if ((long)(x) < 0) { perror(#x); exit(1); } } while (0)

static double now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec * 1e3 + (double)t.tv_nsec / 1e6;
}

static double pass(int cpu, struct kvm_run *run)
{
	struct kvm_regs regs = { .rip = 0x1000, .rflags = 2 };
	double t = now();

	TRY(ioctl(cpu, KVM_SET_REGS, &regs));
	do
		TRY(ioctl(cpu, KVM_RUN, 0));
	while (run->exit_reason == KVM_EXIT_INTR);
	if (run->exit_reason != KVM_EXIT_HLT) {
		fprintf(stderr, "exit %u\n", run->exit_reason);
		exit(1);
	}
	return now() - t;
}

static void row(size_t size, int huge, int used)
{
	/* mov edi, RAM; mov ecx, pages; 1: mov [edi], edi; add edi, 4096; dec ecx; jnz 1b; hlt */
	uint8_t code[] = { 0xbf, 0, 0, 0, 0, 0xb9, 0, 0, 0, 0, 0x89, 0x3f, 0x81, 0xc7, 0, 0x10, 0, 0, 0x49, 0x75, 0xf5, 0xf4 };
	uint32_t start = RAM, pages = (uint32_t)(size >> 12);
	int kvm = open("/dev/kvm", O_RDWR), vm, cpu, length;
	uint8_t *low = mmap(NULL, 0x4000, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	uint8_t *all = mmap(NULL, size + (2 << 20), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
	uint8_t *p = (uint8_t *)(((uintptr_t)all + (2 << 20) - 1) & ~(uintptr_t)((2 << 20) - 1));
	struct kvm_sregs sregs;
	struct kvm_run *run;
	struct rusage a, b;

	TRY(kvm);
	TRY(vm = ioctl(kvm, KVM_CREATE_VM, 0));
	TRY(ioctl(vm, KVM_SET_TSS_ADDR, 0xfffbd000));
	TRY(madvise(p, size, huge ? MADV_HUGEPAGE : MADV_NOHUGEPAGE));
	if (used)
		for (size_t i = 0; i < size; i += 4096)
			p[i] = 1;
	memcpy(code + 1, &start, 4);
	memcpy(code + 6, &pages, 4);
	memcpy(low + 0x1000, code, sizeof(code));
	struct kvm_userspace_memory_region m[2] = {
		{ .slot = 0, .memory_size = 0x4000, .userspace_addr = (uintptr_t)low },
		{ .slot = 1, .guest_phys_addr = RAM, .memory_size = size, .userspace_addr = (uintptr_t)p } };
	TRY(ioctl(vm, KVM_SET_USER_MEMORY_REGION, &m[0]));
	TRY(ioctl(vm, KVM_SET_USER_MEMORY_REGION, &m[1]));
	TRY(cpu = ioctl(vm, KVM_CREATE_VCPU, 0));
	TRY(length = ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0));
	run = mmap(NULL, (size_t)length, PROT_READ | PROT_WRITE, MAP_SHARED, cpu, 0);
	TRY(ioctl(cpu, KVM_GET_SREGS, &sregs));
	struct kvm_segment data = { .limit = 0xffffffff, .selector = 16, .type = 3, .present = 1, .db = 1, .s = 1, .g = 1 };
	sregs.ds = sregs.es = sregs.fs = sregs.gs = sregs.ss = data;
	data.type = 11, data.selector = 8;
	sregs.cs = data;
	sregs.cr0 |= 1;
	TRY(ioctl(cpu, KVM_SET_SREGS, &sregs));
	getrusage(RUSAGE_SELF, &a);
	double first = pass(cpu, run);
	getrusage(RUSAGE_SELF, &b);
	double again = pass(cpu, run);
	printf("%-5s %-4s %8.1f ms  %7.3f us a page  again %7.1f ms  %ld host faults\n", huge ? "2 MB" : "4 KB", used ? "used" : "new",
	    first, first * 1000 / pages, again, b.ru_minflt - a.ru_minflt);
	munmap(all, size + (2 << 20));
}

int main(int argc, char **argv)
{
	size_t size = (size_t)(argc > 1 ? atoi(argv[1]) : 1024) << 20;

	setvbuf(stdout, NULL, _IOLBF, 0);
	for (int round = 0; round < 2; round++)
		for (int i = 0; i < 4; i++)
			row(size, i >> 1, i & 1);
	return 0;
}

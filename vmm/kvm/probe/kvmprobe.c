#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define CAP(n) { #n, KVM_CAP_##n }

static const struct { const char *name; int cap; } caps[] = {
	CAP(USER_MEMORY), CAP(READONLY_MEM), CAP(IRQCHIP), CAP(SPLIT_IRQCHIP),
	CAP(X86_USER_SPACE_MSR), CAP(X86_MSR_FILTER), CAP(IMMEDIATE_EXIT),
	CAP(SYNC_REGS), CAP(TSC_CONTROL), CAP(GET_TSC_KHZ), CAP(VM_TSC_CONTROL),
	CAP(X2APIC_API), CAP(NR_VCPUS), CAP(MAX_VCPUS), CAP(NR_MEMSLOTS),
	CAP(EXCEPTION_PAYLOAD), CAP(X86_TRIPLE_FAULT_EVENT), CAP(VCPU_EVENTS),
	CAP(DEBUGREGS), CAP(XCRS), CAP(XSAVE), CAP(XSAVE2), CAP(EXT_CPUID),
	CAP(TSC_DEADLINE_TIMER), CAP(DISABLE_QUIRKS2), CAP(X86_DISABLE_EXITS),
	CAP(SET_IDENTITY_MAP_ADDR), CAP(SET_TSS_ADDR), CAP(COALESCED_MMIO),
	CAP(COALESCED_PIO), CAP(IOEVENTFD), CAP(INTERNAL_ERROR_DATA),
	CAP(EXIT_ON_EMULATION_FAILURE), CAP(NESTED_STATE), CAP(X86_SMM),
};

static double
now(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static int
must(const char *what, int r)
{
	if (r < 0) {
		printf("FAIL %s: %s\n", what, strerror(errno));
		exit(1);
	}
	return r;
}

/*
 * 1000: mov dx, 0x3f8; mov al, 'K'; out dx, al
 *       mov ecx, 100000; again: out 0x80, al; dec ecx; jnz again
 *       sti; hlt; cli; hlt
 */
static const uint8_t guest[] = {
	0xba, 0xf8, 0x03, 0xb0, 'K', 0xee,
	0x66, 0xb9, 0xa0, 0x86, 0x01, 0x00,
	0xe6, 0x80, 0x66, 0x49, 0x75, 0xfa,
	0xfb, 0xf4, 0xfa, 0xf4,
};

int
main(void)
{
	int kvm = must("open /dev/kvm", open("/dev/kvm", O_RDWR | O_CLOEXEC));
	printf("api_version %d\n", ioctl(kvm, KVM_GET_API_VERSION, 0));
	for (size_t i = 0; i < sizeof(caps) / sizeof(caps[0]); i++)
		printf("cap %-24s %d\n", caps[i].name,
		    ioctl(kvm, KVM_CHECK_EXTENSION, caps[i].cap));

	double t0 = now();
	int vm = must("KVM_CREATE_VM", ioctl(kvm, KVM_CREATE_VM, 0));
	double t1 = now();
	must("KVM_SET_TSS_ADDR", ioctl(vm, KVM_SET_TSS_ADDR, 0xfffbd000));
	uint8_t *mem = mmap(NULL, 0x10000, PROT_READ | PROT_WRITE,
	    MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	memcpy(mem + 0x1000, guest, sizeof(guest));
	struct kvm_userspace_memory_region reg = {
		.slot = 0, .guest_phys_addr = 0, .memory_size = 0x10000,
		.userspace_addr = (uint64_t)(uintptr_t)mem,
	};
	must("KVM_SET_USER_MEMORY_REGION", ioctl(vm, KVM_SET_USER_MEMORY_REGION, &reg));
	int vcpu = must("KVM_CREATE_VCPU", ioctl(vm, KVM_CREATE_VCPU, 0));
	int size = must("KVM_GET_VCPU_MMAP_SIZE", ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0));
	struct kvm_run *run = mmap(NULL, (size_t)size, PROT_READ | PROT_WRITE,
	    MAP_SHARED, vcpu, 0);
	printf("tsc_khz %d\n", ioctl(vcpu, KVM_GET_TSC_KHZ, 0));

	struct kvm_sregs sregs;
	must("KVM_GET_SREGS", ioctl(vcpu, KVM_GET_SREGS, &sregs));
	sregs.cs.base = 0;
	sregs.cs.selector = 0;
	must("KVM_SET_SREGS", ioctl(vcpu, KVM_SET_SREGS, &sregs));
	struct kvm_regs regs = { .rip = 0x1000, .rflags = 2, .rsp = 0x8000 };
	must("KVM_SET_REGS", ioctl(vcpu, KVM_SET_REGS, &regs));
	double t2 = now();

	double first = 0, loop_start = 0, loop_end = 0;
	int io = 0, hlts = 0;
	while (hlts < 2) {
		must("KVM_RUN", ioctl(vcpu, KVM_RUN, 0));
		if (first == 0)
			first = now();
		switch (run->exit_reason) {
		case KVM_EXIT_IO:
			if (run->io.port == 0x3f8) {
				printf("serial '%c'\n",
				    *((char *)run + run->io.data_offset));
				loop_start = now();
			} else
				io++;
			break;
		case KVM_EXIT_HLT:
			if (hlts++ == 0) {
				loop_end = now();
				printf("hlt if_flag=%d ready=%d\n", run->if_flag,
				    run->ready_for_interrupt_injection);
			}
			break;
		default:
			printf("FAIL exit reason %u\n", run->exit_reason);
			return 1;
		}
	}
	printf("create_vm_us %.0f\n", (t1 - t0) * 1e6);
	printf("setup_us %.0f\n", (t2 - t1) * 1e6);
	printf("first_exit_us %.0f\n", (first - t2) * 1e6);
	printf("io_exits %d ns_per_exit %.0f\n", io, (loop_end - loop_start) * 1e9 / io);
	if (io != 100000) {
		printf("FAIL io exits\n");
		return 1;
	}
	printf("ok mini-vm\n");
	return 0;
}

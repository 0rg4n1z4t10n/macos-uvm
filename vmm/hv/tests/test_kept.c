/*
 * A processor that is kept for the next guest (vmx.c with UVM_KEPT), against a made-up Hypervisor.framework: whatever the guest
 * before left in it, the next one starts with the same as the first did on the new processor, or not at all.
 */
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/wait.h>
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm.h>
#include "../keep/keep.h"
#include "check.h"

void uvm_kboot_cr0(int cpu, uint64_t efer, uint64_t cr0) { (void)cpu, (void)efer, (void)cr0; }
void uvm_ahead_saw(uint64_t gpa) { (void)gpa; }
bool bootrom_contains_gpa(uint64_t gpa) { (void)gpa; return (false); }
void *bootrom_gpa2hva(uint64_t gpa, size_t size) { (void)gpa, (void)size; return (NULL); }
void uvm_kvm_memory(void *p, size_t size) { (void)p, (void)size; }

int
sysctlbyname(const char *name, void *value, size_t *size, void *new, size_t new_size)
{
	(void)name, (void)new, (void)new_size;
	memset(value, 0, *size);
	*(uint32_t *)value = 1000000000;
	return (0);
}

/* The host's own fields and the read-only ones aren't the VMM's to touch. */
static bool
refused(uint32_t field)
{
	return ((field & 0x0c00) == 0x0c00 || (field & 0x0c00) == 0x0400 || field >= 0x8000);
}

static struct state {
	uint64_t vmcs[0x8000], reg[HV_X86_REGISTERS_MAX], msr[4096];
	uint8_t fp[4096];
} cpu;
static uint32_t msr_name[4096];
static unsigned msrs, vms, made, flushed;
static uint32_t stuck;

static uint64_t *
msr(uint32_t name)
{
	unsigned i;

	for (i = 0; i < msrs && msr_name[i] != name; i++)
		;
	if (i == msrs)
		msr_name[msrs++] = name;
	return (&cpu.msr[i]);
}

hv_return_t hv_vm_create(hv_vm_options_t f) { (void)f; vms++; return (0); }
hv_return_t hv_vm_destroy(void) { return (0); }
hv_return_t hv_vm_map(hv_uvaddr_t u, hv_gpaddr_t g, size_t s, hv_memory_flags_t f) { (void)u, (void)g, (void)s, (void)f; return (0); }
hv_return_t hv_vm_unmap(hv_gpaddr_t g, size_t s) { (void)g, (void)s; return (0); }
hv_return_t hv_vm_protect(hv_gpaddr_t g, size_t s, hv_memory_flags_t f) { (void)g, (void)s, (void)f; return (0); }
hv_return_t hv_vcpu_create(hv_vcpuid_t *v, hv_vcpu_options_t f) { (void)f; made++; *v = 0; return (0); }
hv_return_t hv_vcpu_destroy(hv_vcpuid_t v) { (void)v; return (0); }
hv_return_t hv_vcpu_interrupt(hv_vcpuid_t *v, unsigned n) { (void)v, (void)n; return (0); }
hv_return_t hv_vcpu_flush(hv_vcpuid_t v) { (void)v; return (0); }
hv_return_t hv_vcpu_invalidate_tlb(hv_vcpuid_t v) { (void)v; flushed++; return (0); }
hv_return_t hv_vcpu_run(hv_vcpuid_t v) { (void)v; return (0); }
hv_return_t hv_vcpu_enable_native_msr(hv_vcpuid_t v, uint32_t m, _Bool e) { (void)v, (void)e; (void)msr(m); return (0); }
hv_return_t hv_vcpu_read_msr(hv_vcpuid_t v, uint32_t m, uint64_t *x) { (void)v; *x = *msr(m); return (0); }
hv_return_t hv_vcpu_write_msr(hv_vcpuid_t v, uint32_t m, uint64_t x) { (void)v; *msr(m) = x; return (0); }
hv_return_t hv_vcpu_read_fpstate(hv_vcpuid_t v, void *b, size_t s) { (void)v; memcpy(b, cpu.fp, s); return (0); }
hv_return_t hv_vcpu_write_fpstate(hv_vcpuid_t v, const void *b, size_t s) { (void)v; memcpy(cpu.fp, b, s); return (0); }
hv_return_t hv_vmx_read_capability(hv_vmx_capability_t c, uint64_t *x) { (void)c; *x = 0xffffffff00000000ull; return (0); }
hv_return_t hv_vmx_vcpu_set_apic_address(hv_vcpuid_t v, hv_gpaddr_t g) { (void)v, (void)g; return (0); }

hv_return_t
hv_vmx_vcpu_read_vmcs(hv_vcpuid_t v, uint32_t field, uint64_t *x)
{
	(void)v;
	if (refused(field))
		return (1);
	*x = cpu.vmcs[field];
	return (0);
}

hv_return_t
hv_vmx_vcpu_write_vmcs(hv_vcpuid_t v, uint32_t field, uint64_t x)
{
	(void)v;
	if (refused(field))
		return (1);
	if (field != stuck)
		cpu.vmcs[field] = x;
	return (0);
}

hv_return_t
hv_vcpu_read_register(hv_vcpuid_t v, hv_x86_reg_t r, uint64_t *x)
{
	(void)v;
	*x = cpu.reg[r];
	return (0);
}

hv_return_t
hv_vcpu_write_register(hv_vcpuid_t v, hv_x86_reg_t r, uint64_t x)
{
	(void)v;
	cpu.reg[r] = x;
	return (0);
}

static struct keep keep = { .size = sizeof(keep), .real = { .mmap = mmap } };
struct keep *uvm_keep = &keep;

/* Every field that Apple's framework lets the VMM write, by name in the framework's own header (tests/shim-hv). */
static const uint32_t fields[] = {
	VMCS_GUEST_ES, VMCS_GUEST_CS, VMCS_GUEST_SS, VMCS_GUEST_DS, VMCS_GUEST_FS, VMCS_GUEST_GS, VMCS_GUEST_LDTR, VMCS_GUEST_TR,
	0x2010, 0x2800, VMCS_GUEST_IA32_DEBUGCTL, 0x2804, VMCS_GUEST_IA32_EFER, 0x280a, 0x280c, 0x280e, 0x2810,
	VMCS_CTRL_PIN_BASED, VMCS_CTRL_CPU_BASED, VMCS_CTRL_EXC_BITMAP, 0x4006, 0x4008, 0x400a, VMCS_CTRL_VMEXIT_CONTROLS,
	VMCS_CTRL_VMENTRY_CONTROLS, VMCS_CTRL_VMENTRY_IRQ_INFO, VMCS_CTRL_VMENTRY_EXC_ERROR, VMCS_CTRL_VMENTRY_INSTR_LEN,
	0x401c, VMCS_CTRL_CPU_BASED2, 0x4800, 0x4802, 0x4804, 0x4806, 0x4808, 0x480a, 0x480c, 0x480e, 0x4810, 0x4812, 0x4814, 0x4816,
	0x4818, 0x481a, 0x481c, 0x481e, 0x4820, 0x4822, 0x4824, 0x4826, 0x482a, 0x6000, 0x6002, 0x6004, 0x6006, 0x6800, 0x6802,
	0x6804, 0x6806, 0x6808, 0x680a, 0x680c, 0x680e, 0x6810, 0x6812, 0x6814, 0x6816, 0x6818, 0x681a, 0x681c, 0x681e, 0x6820,
	0x6822, 0x6824, 0x6826,
};

static void
start_guest(void)
{
	void *vm;

	CHECK(vmm_ops_intel.init() == 0);
	vm = vmm_ops_intel.vm_init(NULL);
	CHECK(vm != NULL && vmm_ops_intel.vcpu_init(vm, 0) == 0);
}

static void
leave_marks(void)
{
	for (size_t i = 0; i < nitems(fields); i++)
		cpu.vmcs[fields[i]] = 0x5ec2e7f1d08bull + i;
	for (int i = 0; i < HV_X86_REGISTERS_MAX; i++)
		cpu.reg[i] = 0x5ec2e7f1d08bull * (uint64_t)(i + 3);
	for (unsigned i = 0; i < msrs; i++)
		if (msr_name[i] != 0x10)	/* the clock runs on */
			cpu.msr[i] = 0x5ec2e7f1d08bull + i;
	memset(cpu.fp, 0x5e, sizeof(cpu.fp));
}

static void
test_next_guest(void)
{
	static struct state first;

	/* Apple's framework doesn't start with zeros everywhere. */
	for (size_t i = 0; i < nitems(fields); i++)
		cpu.vmcs[fields[i]] = i * 0x11;
	cpu.reg[HV_X86_XCR0] = 1;
	cpu.reg[HV_X86_DR6] = 0xffff0ff0;
	cpu.fp[0] = 0x7f, cpu.fp[1] = 3;
	start_guest();
	first = cpu;
	for (int i = 0; i < 3; i++) {
		leave_marks();
		start_guest();
		CHECK(memcmp(first.vmcs, cpu.vmcs, sizeof(cpu.vmcs)) == 0);
		CHECK(memcmp(first.reg, cpu.reg, sizeof(cpu.reg)) == 0);
		CHECK(memcmp(first.msr, cpu.msr, sizeof(cpu.msr)) == 0);
		CHECK(memcmp(first.fp, cpu.fp, sizeof(cpu.fp)) == 0);
	}
	CHECK(vms == 1 && made == 1 && flushed == 3);
}

/* A field that keeps what the guest before wrote: no guest starts on it. */
static void
test_stuck(void)
{
	int status;
	pid_t child;

	leave_marks();
	stuck = VMCS_GUEST_IA32_DEBUGCTL;
	if ((child = fork()) == 0) {
		close(2);
		start_guest();
		_exit(0);
	}
	CHECK(waitpid(child, &status, 0) == child && WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
	stuck = 0;
}

int
main(void)
{
	RUN(test_next_guest());
	RUN(test_stuck());
	return (0);
}

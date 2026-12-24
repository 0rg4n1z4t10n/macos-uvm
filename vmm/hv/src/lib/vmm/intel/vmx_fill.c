/* The run loop of UVM_VMM_FILL's processor (lib/fill.c) on Hypervisor.framework. */

#include <stdio.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/fill.h>
#include <xhyve/vmm/intel/vmcs.h>

static int
run(int vcpu);

/* A thread that ends while its processor still exists took GitHub's Macs down (hvbench par, sessions 081 and 082). */
int
uvm_fill_run(int vcpu)
{
	int error = run(vcpu);

	hv_vcpu_destroy((hv_vcpuid_t)vcpu);
	return (error);
}

static int
run(int vcpu)
{
	hv_vcpuid_t id = (hv_vcpuid_t)vcpu;
	uint64_t reason, rip, gpa, last = ~0ull, n, at;
	int same = 0;

	for (;;) {
		if (hv_vcpu_run(id) != HV_SUCCESS) {
			fprintf(stderr, "uvm-vmm: fill: the processor did not start: exit %#llx, error %llu\n",
			    (unsigned long long)vmcs_read(vcpu, VMCS_EXIT_REASON),
			    (unsigned long long)vmcs_instruction_error(vcpu));
			return (-1);
		}
		reason = vmcs_exit_reason(vcpu);
		switch (reason) {
		case EXIT_REASON_EXT_INTR:
			break;
		case EXIT_REASON_EPT_FAULT:
			/* A page that the guest's memory map keeps from writes would come back for ever. */
			if ((gpa = vmcs_gpa(vcpu)) != last) {
				last = gpa;
				same = 0;
			} else if (++same == 8) {
				hv_vcpu_read_register(id, HV_X86_RIP, &rip);
				hv_vcpu_write_register(id, HV_X86_RIP, rip + 4);
				uvm_fill_skipped();
				same = 0;
			}
			break;
		case EXIT_REASON_INOUT:
			if (!uvm_fill_next(&at, &n))
				return (0);
			hv_vcpu_read_register(id, HV_X86_RIP, &rip);
			hv_vcpu_write_register(id, HV_X86_RIP, rip + vmexit_instruction_length(vcpu));
			hv_vcpu_write_register(id, HV_X86_RDI, at);
			hv_vcpu_write_register(id, HV_X86_RCX, n);
			break;
		default:
			hv_vcpu_read_register(id, HV_X86_RIP, &rip);
			fprintf(stderr, "uvm-vmm: fill: exit %llu at %#llx\n", (unsigned long long)reason, (unsigned long long)rip);
			return (-1);
		}
	}
}

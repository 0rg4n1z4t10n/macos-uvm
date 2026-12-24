/* Hypervisor.framework's VMX calls that uvm-vmm uses (see hv.h). */
#pragma once

#include <Hypervisor/hv.h>
#include <Hypervisor/hv_arch_vmx.h>

typedef enum {
	HV_VMX_CAP_PINBASED = 0,
	HV_VMX_CAP_PROCBASED = 1,
	HV_VMX_CAP_PROCBASED2 = 2,
	HV_VMX_CAP_ENTRY = 3,
	HV_VMX_CAP_EXIT = 4,
	HV_VMX_CAP_PREEMPTION_TIMER = 32,
} hv_vmx_capability_t;

hv_return_t hv_vmx_read_capability(hv_vmx_capability_t field, uint64_t *value);
hv_return_t hv_vmx_vcpu_read_vmcs(hv_vcpuid_t vcpu, uint32_t field, uint64_t *value);
hv_return_t hv_vmx_vcpu_write_vmcs(hv_vcpuid_t vcpu, uint32_t field, uint64_t value);
hv_return_t hv_vmx_vcpu_set_apic_address(hv_vcpuid_t vcpu, hv_gpaddr_t gpa);

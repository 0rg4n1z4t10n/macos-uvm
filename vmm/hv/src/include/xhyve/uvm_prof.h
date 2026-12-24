#pragma once
#include <stdint.h>

extern int uvm_prof_on;

void uvm_prof_init(void);
void uvm_prof_stop(void);

void uvm_prof_vcpu_enter(int vcpu);
void uvm_prof_vcpu_exit(int vcpu, uint64_t rip, uint32_t reason, uint64_t qual);
void uvm_prof_vcpu_suspend(int vcpu);

/* vCPU thread, right before hv_vcpu_run */
static inline void
uvm_prof_enter(int vcpu)
{
	if (uvm_prof_on)
		uvm_prof_vcpu_enter(vcpu);
}

/* vCPU thread, right after hv_vcpu_run, before the exit is handled */
static inline void
uvm_prof_exit(int vcpu, uint64_t rip, uint32_t reason, uint64_t qual)
{
	if (uvm_prof_on)
		uvm_prof_vcpu_exit(vcpu, rip, reason, qual);
}

/* vCPU thread, when the VM is suspended and this vCPU won't enter again */
static inline void
uvm_prof_suspend(int vcpu)
{
	if (uvm_prof_on)
		uvm_prof_vcpu_suspend(vcpu);
}

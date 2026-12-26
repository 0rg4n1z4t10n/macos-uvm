#pragma once
#include <stddef.h>
#include <stdint.h>

void uvm_kboot_cr0(int vcpu, uint64_t old_efer, uint64_t new_cr0);
uint64_t uvm_kboot_load(int vcpu, uint64_t rip);
void uvm_kboot_memdump(const char *dir);

#include <xhyve/vmm/vmm_common.h>
int uvm_vmx_getreg(int vcpu, enum vm_reg_name reg, uint64_t *retval);
int uvm_vmx_getdesc(int vcpu, enum vm_reg_name reg, struct seg_desc *desc);

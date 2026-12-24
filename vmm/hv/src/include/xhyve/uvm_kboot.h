#pragma once
#include <stdint.h>

void uvm_kboot_cr0(int vcpu, uint64_t old_efer, uint64_t new_cr0);
uint64_t uvm_kboot_load(int vcpu, uint64_t rip);

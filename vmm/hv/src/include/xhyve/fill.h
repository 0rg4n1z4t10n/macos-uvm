#pragma once

#include <stdbool.h>
#include <stdint.h>

void uvm_fill_start(int vcpu);
void uvm_fill_saw(void);
bool uvm_fill_next(uint64_t *gpa, uint64_t *pages);
void uvm_fill_skipped(void);
int uvm_fill_run(int vcpu);

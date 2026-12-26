#pragma once

#include <stdint.h>

/* The processors that the guest hasn't started yet use memory ahead of the first one (ahead.c). */
void uvm_ahead_init(int processors);
void uvm_ahead_run(int vcpu);
void uvm_ahead_stop(int vcpu);
void uvm_ahead_saw(uint64_t gpa);

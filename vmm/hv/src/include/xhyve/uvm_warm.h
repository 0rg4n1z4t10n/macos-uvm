#pragma once

#include <stdint.h>

void uvm_warm_start(uint64_t low, uint64_t high, uint64_t budget, int threads, int guest_cpus);

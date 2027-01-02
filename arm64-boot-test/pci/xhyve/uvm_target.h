/* Apple silicon's side of vmm/hv/src/include/xhyve/uvm_target.h. */
#pragma once

#include "../quick.h"
#include "support/misc.h"

static inline void uvm_device_thread(void) { quick_thread(); }

static inline void uvm_guest_called(void) { }

#define UVM_DISK_THREADS 4
#define UVM_DISK_QUEUE 256
#define UVM_DISK_READ_NOW_KB 64

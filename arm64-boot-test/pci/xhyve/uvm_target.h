/* Apple silicon's side of vmm/hv/src/include/xhyve/uvm_target.h. */
#pragma once

#include "../quick.h"

#define uvm_guest_written(gpa, len) ((void)0)

static inline void uvm_device_thread(void) { quick_thread(); }

static inline void uvm_guest_called(void) { }

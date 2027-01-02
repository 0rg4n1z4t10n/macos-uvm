/* Apple silicon's side of vmm/hv/src/include/xhyve/support/misc.h. */
#pragma once

#include "../xhyve.h"

/* Hypervisor.framework sees what a device writes to the guest's memory. */
#define uvm_guest_written(gpa, len) ((void)0)
#define uvm_host_written(at, len) ((void)0)

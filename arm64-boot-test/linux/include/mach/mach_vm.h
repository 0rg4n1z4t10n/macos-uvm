#pragma once
#include <mach/mach.h>

kern_return_t mach_vm_read_overwrite(vm_map_t from, mach_vm_address_t at, mach_vm_size_t size, mach_vm_address_t to, mach_vm_size_t *done);

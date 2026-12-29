#pragma once
#include <mach/mach.h>

kern_return_t mach_vm_read_overwrite(vm_map_t from, mach_vm_address_t at, mach_vm_size_t size, mach_vm_address_t to, mach_vm_size_t *done);
kern_return_t mach_vm_region_recurse(vm_map_t map, mach_vm_address_t *at, mach_vm_size_t *size, natural_t *depth, vm_region_recurse_info_t info, mach_msg_type_number_t *count);

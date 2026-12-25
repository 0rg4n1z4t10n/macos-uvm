#pragma once
#include <stdint.h>
typedef int kern_return_t;
typedef int mach_port_t;
typedef uint64_t mach_vm_address_t, mach_vm_size_t;
#define MACH_PORT_NULL 0
#define VM_FLAGS_FIXED 0
#define VM_FLAGS_OVERWRITE 0x4000
#define VM_PROT_DEFAULT 3
#define VM_PROT_ALL 7
#define VM_INHERIT_NONE 2
int mach_vm_map(int task, mach_vm_address_t *at, uint64_t size, uint64_t mask, int flags, mach_port_t entry, uint64_t offset, int copy, int now, int most, int inherit);

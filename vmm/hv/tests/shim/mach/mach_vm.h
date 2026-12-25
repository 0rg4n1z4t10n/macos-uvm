#pragma once
#include <stdint.h>
typedef int kern_return_t;
typedef uint64_t mach_vm_address_t;
#define VM_FLAGS_FIXED 0
#define VM_FLAGS_OVERWRITE 0x4000
#define VM_FLAGS_SUPERPAGE_SIZE_2MB 0x20000
int mach_vm_allocate(int task, mach_vm_address_t *at, uint64_t size, int flags);

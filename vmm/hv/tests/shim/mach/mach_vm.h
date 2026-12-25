#pragma once
#include <stdint.h>
typedef int kern_return_t;
typedef int mach_port_t;
typedef uint64_t mach_vm_address_t, mach_vm_size_t;
#define KERN_PROTECTION_FAILURE 2
#define KERN_INVALID_ARGUMENT 4
#define MACH_PORT_NULL 0
#define VM_FLAGS_FIXED 0
#define VM_FLAGS_ANYWHERE 1
#define VM_FLAGS_OVERWRITE 0x4000
#define VM_FLAGS_SUPERPAGE_SIZE_2MB 0x20000
#define VM_PROT_DEFAULT 3
#define VM_PROT_ALL 7
#define VM_INHERIT_NONE 2
int mach_vm_allocate(int task, mach_vm_address_t *at, uint64_t size, int flags);
int mach_make_memory_entry_64(int task, mach_vm_size_t *size, uint64_t offset, int protection, mach_port_t *entry, mach_port_t parent);
int mach_vm_map(int task, mach_vm_address_t *at, uint64_t size, uint64_t mask, int flags, mach_port_t entry, uint64_t offset, int copy, int now, int most, int inherit);
int mach_vm_deallocate(int task, mach_vm_address_t at, uint64_t size);

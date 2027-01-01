#pragma once
/* The few calls that the devices make to Hypervisor.framework on Intel; engine.c has them. */
#include <stddef.h>
#include <stdint.h>
typedef int hv_return_t;
typedef unsigned hv_vcpuid_t;
#define HV_SUCCESS 0
#define HV_MEMORY_READ 1
#define HV_MEMORY_WRITE 2
#define HV_MEMORY_EXEC 4
#define hv_vm_map uvm_engine_map
#define hv_vm_unmap uvm_engine_unmap
#define hv_vcpu_read_fpstate uvm_engine_read_fpstate
#define hv_vcpu_write_fpstate uvm_engine_write_fpstate
hv_return_t hv_vm_map(const void *uva, uint64_t gpa, size_t size, unsigned flags);
hv_return_t hv_vm_unmap(uint64_t gpa, size_t size);
hv_return_t hv_vcpu_read_fpstate(hv_vcpuid_t vcpu, void *buf, size_t size);
hv_return_t hv_vcpu_write_fpstate(hv_vcpuid_t vcpu, const void *buf, size_t size);

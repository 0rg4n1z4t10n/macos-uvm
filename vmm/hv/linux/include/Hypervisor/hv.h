#pragma once
#include <stddef.h>
#include <stdint.h>
typedef int hv_return_t;
typedef unsigned hv_vcpuid_t;
#define HV_SUCCESS 0
#define HV_ERROR 0xfae94001
#define HV_MEMORY_READ 1
#define HV_MEMORY_WRITE 2
#define HV_MEMORY_EXEC 4
hv_return_t hv_vm_map(const void *uva, uint64_t gpa, size_t size, unsigned flags);
hv_return_t hv_vm_unmap(uint64_t gpa, size_t size);
hv_return_t hv_vcpu_read_fpstate(hv_vcpuid_t vcpu, void *buf, size_t size);
hv_return_t hv_vcpu_write_fpstate(hv_vcpuid_t vcpu, const void *buf, size_t size);
hv_return_t hv_vm_protect(uint64_t gpa, size_t size, unsigned flags);

/* The part of Apple's Hypervisor.framework for arm64 that the engine calls, on Linux's KVM. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef int32_t hv_return_t;
typedef uint64_t hv_vcpu_t;
typedef uint64_t hv_memory_flags_t;
typedef uint16_t hv_sys_reg_t;
typedef struct hv_vm_config *hv_vm_config_t;
typedef struct hv_vcpu_config *hv_vcpu_config_t;
typedef struct { uint64_t half[2]; } hv_simd_fp_uchar16_t;

#define HV_SUCCESS 0
#define HV_ERROR (-1)
#define HV_MEMORY_READ 1
#define HV_MEMORY_WRITE 2
#define HV_MEMORY_EXEC 4

typedef enum { HV_IPA_GRANULE_4KB, HV_IPA_GRANULE_16KB } hv_ipa_granule_t;
typedef enum { HV_INTERRUPT_TYPE_IRQ, HV_INTERRUPT_TYPE_FIQ } hv_interrupt_type_t;
typedef enum { HV_SIMD_FP_REG_Q0 } hv_simd_fp_reg_t;
typedef enum {
	HV_REG_X0, HV_REG_X1, HV_REG_X18 = 18, HV_REG_LR = 30, HV_REG_PC, HV_REG_FPCR, HV_REG_FPSR, HV_REG_CPSR
} hv_reg_t;
typedef enum {
	HV_EXIT_REASON_CANCELED, HV_EXIT_REASON_EXCEPTION, HV_EXIT_REASON_VTIMER_ACTIVATED, HV_EXIT_REASON_UNKNOWN
} hv_exit_reason_t;

typedef struct { uint64_t syndrome, virtual_address, physical_address; } hv_vcpu_exit_exception_t;
typedef struct { hv_exit_reason_t reason; hv_vcpu_exit_exception_t exception; } hv_vcpu_exit_t;

#define HV_SYS_REG(op0, op1, crn, crm, op2) ((op0) << 14 | (op1) << 11 | (crn) << 7 | (crm) << 3 | (op2))
static const hv_sys_reg_t HV_SYS_REG_SCTLR_EL1 = HV_SYS_REG(3, 0, 1, 0, 0);
static const hv_sys_reg_t HV_SYS_REG_ACTLR_EL1 = HV_SYS_REG(3, 0, 1, 0, 1);
static const hv_sys_reg_t HV_SYS_REG_CPACR_EL1 = HV_SYS_REG(3, 0, 1, 0, 2);
static const hv_sys_reg_t HV_SYS_REG_TTBR0_EL1 = HV_SYS_REG(3, 0, 2, 0, 0);
static const hv_sys_reg_t HV_SYS_REG_TTBR1_EL1 = HV_SYS_REG(3, 0, 2, 0, 1);
static const hv_sys_reg_t HV_SYS_REG_TCR_EL1 = HV_SYS_REG(3, 0, 2, 0, 2);
static const hv_sys_reg_t HV_SYS_REG_ELR_EL1 = HV_SYS_REG(3, 0, 4, 0, 1);
static const hv_sys_reg_t HV_SYS_REG_ESR_EL1 = HV_SYS_REG(3, 0, 5, 2, 0);
static const hv_sys_reg_t HV_SYS_REG_FAR_EL1 = HV_SYS_REG(3, 0, 6, 0, 0);
static const hv_sys_reg_t HV_SYS_REG_MAIR_EL1 = HV_SYS_REG(3, 0, 10, 2, 0);
static const hv_sys_reg_t HV_SYS_REG_VBAR_EL1 = HV_SYS_REG(3, 0, 12, 0, 0);
static const hv_sys_reg_t HV_SYS_REG_TPIDR_EL1 = HV_SYS_REG(3, 0, 13, 0, 4);
static const hv_sys_reg_t HV_SYS_REG_CNTV_CTL_EL0 = HV_SYS_REG(3, 3, 14, 3, 1);
static const hv_sys_reg_t HV_SYS_REG_CNTV_CVAL_EL0 = HV_SYS_REG(3, 3, 14, 3, 2);
static const hv_sys_reg_t HV_SYS_REG_SP_EL1 = HV_SYS_REG(3, 4, 4, 1, 0);

hv_vm_config_t _Nullable hv_vm_config_create(void);
hv_return_t hv_vm_config_get_max_ipa_size(uint32_t *_Nonnull bits);
hv_return_t hv_vm_config_set_ipa_size(hv_vm_config_t _Nullable config, uint32_t bits);
hv_return_t hv_vm_config_set_ipa_granule(hv_vm_config_t _Nullable config, hv_ipa_granule_t granule);
hv_return_t hv_vm_create(hv_vm_config_t _Nullable config);
hv_return_t hv_vm_map(void *_Nonnull addr, uint64_t ipa, size_t size, hv_memory_flags_t flags);
hv_return_t hv_vm_unmap(uint64_t ipa, size_t size);
hv_return_t hv_vcpu_create(hv_vcpu_t *_Nonnull vcpu, hv_vcpu_exit_t *_Nullable *_Nonnull exit, hv_vcpu_config_t _Nullable config);
hv_return_t hv_vcpu_run(hv_vcpu_t vcpu);
hv_return_t hv_vcpus_exit(hv_vcpu_t *_Nonnull vcpus, uint32_t count);
hv_return_t hv_vcpu_get_reg(hv_vcpu_t vcpu, hv_reg_t reg, uint64_t *_Nonnull value);
hv_return_t hv_vcpu_set_reg(hv_vcpu_t vcpu, hv_reg_t reg, uint64_t value);
hv_return_t hv_vcpu_get_simd_fp_reg(hv_vcpu_t vcpu, hv_simd_fp_reg_t reg, hv_simd_fp_uchar16_t *_Nonnull value);
hv_return_t hv_vcpu_set_simd_fp_reg(hv_vcpu_t vcpu, hv_simd_fp_reg_t reg, hv_simd_fp_uchar16_t value);
hv_return_t hv_vcpu_get_sys_reg(hv_vcpu_t vcpu, hv_sys_reg_t reg, uint64_t *_Nonnull value);
hv_return_t hv_vcpu_set_sys_reg(hv_vcpu_t vcpu, hv_sys_reg_t reg, uint64_t value);
hv_return_t hv_vcpu_set_pending_interrupt(hv_vcpu_t vcpu, hv_interrupt_type_t type, bool pending);
hv_return_t hv_vcpu_get_vtimer_offset(hv_vcpu_t vcpu, uint64_t *_Nonnull offset);
hv_return_t hv_vcpu_set_vtimer_offset(hv_vcpu_t vcpu, uint64_t offset);
hv_return_t hv_vcpu_set_vtimer_mask(hv_vcpu_t vcpu, bool masked);

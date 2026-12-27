#pragma once
#include <arm_neon.h>
#include <CoreFoundation/CoreFoundation.h>

typedef int hv_return_t;
typedef uint64_t hv_ipa_t, hv_vcpu_t;
typedef struct hv_vm_config *hv_vm_config_t;
typedef struct hv_vcpu_config *hv_vcpu_config_t;
typedef struct hv_gic_config *hv_gic_config_t;
typedef uint8x16_t hv_simd_fp_uchar16_t;
enum { HV_SUCCESS = 0 };
enum { HV_MEMORY_READ = 1, HV_MEMORY_WRITE = 2, HV_MEMORY_EXEC = 4 };
typedef enum : uint32_t { HV_REG_X0 = 0, HV_REG_PC = 31, HV_REG_CPSR = 34 } hv_reg_t;
typedef enum : uint32_t { HV_SIMD_FP_REG_Q0 = 0 } hv_simd_fp_reg_t;
typedef enum : uint32_t { HV_EXIT_REASON_CANCELED = 0, HV_EXIT_REASON_EXCEPTION = 1, HV_EXIT_REASON_VTIMER_ACTIVATED = 2 } hv_exit_reason_t;
typedef struct {
    hv_exit_reason_t reason;
    struct { uint64_t syndrome, virtual_address; hv_ipa_t physical_address; } exception;
} hv_vcpu_exit_t;
/* op0, op1, CRn, CRm and op2 of the register, as in the instruction. */
typedef enum : uint16_t {
    HV_SYS_REG_APDAKEYHI_EL1 = 0xc111,
    HV_SYS_REG_APDAKEYLO_EL1 = 0xc110,
    HV_SYS_REG_APDBKEYHI_EL1 = 0xc113,
    HV_SYS_REG_APDBKEYLO_EL1 = 0xc112,
    HV_SYS_REG_APGAKEYHI_EL1 = 0xc119,
    HV_SYS_REG_APGAKEYLO_EL1 = 0xc118,
    HV_SYS_REG_APIAKEYHI_EL1 = 0xc109,
    HV_SYS_REG_APIAKEYLO_EL1 = 0xc108,
    HV_SYS_REG_APIBKEYHI_EL1 = 0xc10b,
    HV_SYS_REG_APIBKEYLO_EL1 = 0xc10a,
    HV_SYS_REG_CNTV_CTL_EL0 = 0xdf19,
    HV_SYS_REG_CNTV_CVAL_EL0 = 0xdf1a,
    HV_SYS_REG_CPACR_EL1 = 0xc082,
    HV_SYS_REG_ELR_EL1 = 0xc201,
    HV_SYS_REG_ESR_EL1 = 0xc290,
    HV_SYS_REG_FAR_EL1 = 0xc300,
    HV_SYS_REG_ID_AA64PFR0_EL1 = 0xc020,
    HV_SYS_REG_ID_AA64PFR1_EL1 = 0xc021,
    HV_SYS_REG_MIDR_EL1 = 0xc000,
    HV_SYS_REG_MPIDR_EL1 = 0xc005,
    HV_SYS_REG_SCTLR_EL1 = 0xc080,
    HV_SYS_REG_SPSR_EL1 = 0xc200,
    HV_SYS_REG_SP_EL0 = 0xc208,
    HV_SYS_REG_SP_EL1 = 0xe208,
    HV_SYS_REG_TCR_EL1 = 0xc102,
    HV_SYS_REG_TTBR0_EL1 = 0xc100,
    HV_SYS_REG_TTBR1_EL1 = 0xc101,
    HV_SYS_REG_VBAR_EL1 = 0xc600,
} hv_sys_reg_t;
/* The offset of the register in the distributor. */
typedef enum : uint16_t { HV_GIC_DISTRIBUTOR_REG_GICD_ISPENDR1 = 0x204 } hv_gic_distributor_reg_t;

FRAMEWORK hv_vm_config_t hv_vm_config_create(void);
FRAMEWORK hv_return_t hv_vm_config_get_max_ipa_size(uint32_t *bits);
FRAMEWORK hv_return_t hv_vm_config_set_ipa_size(hv_vm_config_t, uint32_t bits);
FRAMEWORK hv_return_t hv_vm_create(hv_vm_config_t);
FRAMEWORK hv_return_t hv_vm_map(void *, hv_ipa_t, size_t, uint64_t flags);
FRAMEWORK hv_return_t hv_vm_unmap(hv_ipa_t, size_t);
FRAMEWORK hv_return_t hv_vm_protect(hv_ipa_t, size_t, uint64_t flags);
typedef uint16_t hv_feature_reg_t;
enum { HV_FEATURE_REG_ID_AA64PFR0_EL1 = 7 };
FRAMEWORK hv_vcpu_config_t hv_vcpu_config_create(void);
FRAMEWORK hv_return_t hv_vcpu_config_get_feature_reg(hv_vcpu_config_t, hv_feature_reg_t, uint64_t *);
FRAMEWORK hv_return_t hv_vcpu_create(hv_vcpu_t *, hv_vcpu_exit_t **, hv_vcpu_config_t);
FRAMEWORK hv_return_t hv_vcpu_destroy(hv_vcpu_t);
FRAMEWORK hv_return_t hv_vm_destroy(void);
FRAMEWORK hv_return_t hv_vcpu_run(hv_vcpu_t);
FRAMEWORK hv_return_t hv_vcpus_exit(hv_vcpu_t *, uint32_t count);
FRAMEWORK hv_return_t hv_vcpu_get_exec_time(hv_vcpu_t, uint64_t *);
FRAMEWORK hv_return_t hv_vcpu_get_reg(hv_vcpu_t, hv_reg_t, uint64_t *);
FRAMEWORK hv_return_t hv_vcpu_set_reg(hv_vcpu_t, hv_reg_t, uint64_t);
FRAMEWORK hv_return_t hv_vcpu_get_simd_fp_reg(hv_vcpu_t, hv_simd_fp_reg_t, hv_simd_fp_uchar16_t *);
FRAMEWORK hv_return_t hv_vcpu_set_simd_fp_reg(hv_vcpu_t, hv_simd_fp_reg_t, hv_simd_fp_uchar16_t);
FRAMEWORK hv_return_t hv_vcpu_get_sys_reg(hv_vcpu_t, hv_sys_reg_t, uint64_t *);
FRAMEWORK hv_return_t hv_vcpu_set_sys_reg(hv_vcpu_t, hv_sys_reg_t, uint64_t);
typedef enum : uint32_t { HV_INTERRUPT_TYPE_IRQ = 0, HV_INTERRUPT_TYPE_FIQ = 1 } hv_interrupt_type_t;
FRAMEWORK hv_return_t hv_vcpu_set_pending_interrupt(hv_vcpu_t, hv_interrupt_type_t, bool);
FRAMEWORK hv_return_t hv_vcpu_set_vtimer_mask(hv_vcpu_t, bool);
FRAMEWORK hv_return_t hv_vcpu_set_vtimer_offset(hv_vcpu_t, uint64_t);
FRAMEWORK hv_gic_config_t hv_gic_config_create(void);
FRAMEWORK hv_return_t hv_gic_config_set_distributor_base(hv_gic_config_t, hv_ipa_t);
FRAMEWORK hv_return_t hv_gic_config_set_redistributor_base(hv_gic_config_t, hv_ipa_t);
FRAMEWORK hv_return_t hv_gic_create(hv_gic_config_t);
FRAMEWORK hv_return_t hv_gic_get_distributor_base_alignment(size_t *);
FRAMEWORK hv_return_t hv_gic_get_distributor_size(size_t *);
FRAMEWORK hv_return_t hv_gic_get_redistributor_base(hv_vcpu_t, hv_ipa_t *);
FRAMEWORK hv_return_t hv_gic_get_redistributor_base_alignment(size_t *);
FRAMEWORK hv_return_t hv_gic_get_redistributor_region_size(size_t *);
FRAMEWORK hv_return_t hv_gic_get_redistributor_size(size_t *);
FRAMEWORK hv_return_t hv_gic_get_spi_interrupt_range(uint32_t *first, uint32_t *count);
FRAMEWORK hv_return_t hv_gic_set_distributor_reg(hv_gic_distributor_reg_t, uint64_t);
FRAMEWORK hv_return_t hv_gic_set_spi(uint32_t interrupt, bool level);

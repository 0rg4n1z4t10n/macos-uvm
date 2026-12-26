// The smallest guest for Apple's Hypervisor.framework on Intel, for hvbench.c, hvstress.c and hvkeep.c.
#define PAGE 4096ull
#define MB (1ull << 20)
#define CODE 0x1000u
#define RAM_GPA 0x10000000u

#define CHECK(x) do { hv_return_t r_ = (x); if (r_ != HV_SUCCESS) { \
    printf("FAIL %s = 0x%x\n", #x, (unsigned)r_); fflush(stdout); _exit(1); } } while (0)

static __thread hv_vcpuid_t g_vcpu;
static uint8_t *g_code;

static uint64_t rd(uint32_t field) {
    uint64_t v = 0;
    hv_vmx_vcpu_read_vmcs(g_vcpu, field, &v);
    return v;
}

static void wr(uint32_t field, uint64_t v) { hv_vmx_vcpu_write_vmcs(g_vcpu, field, v); }

static uint64_t ctrl(hv_vmx_capability_t cap, uint64_t want) {
    uint64_t c = 0;
    CHECK(hv_vmx_read_capability(cap, &c));
    return (want | (c & 0xffffffff)) & (c >> 32);
}

static void vm_setup(void) {
    CHECK(hv_vm_create(HV_VM_DEFAULT));
    g_code = mmap(NULL, 16 * PAGE, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (g_code == MAP_FAILED) { printf("mmap: %s\n", strerror(errno)); _exit(1); }
    memset(g_code, 0xf4, 16 * PAGE);
    CHECK(hv_vm_map(g_code, 0, 16 * PAGE, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
}

// Flat 32-bit protected mode, paging off, interrupts off.
static void vcpu_state(void) {
    static const uint32_t sel[] = {VMCS_GUEST_CS, VMCS_GUEST_DS, VMCS_GUEST_ES,
                                   VMCS_GUEST_FS, VMCS_GUEST_GS, VMCS_GUEST_SS};
    static const uint32_t base[] = {VMCS_GUEST_CS_BASE, VMCS_GUEST_DS_BASE, VMCS_GUEST_ES_BASE,
                                    VMCS_GUEST_FS_BASE, VMCS_GUEST_GS_BASE, VMCS_GUEST_SS_BASE};
    static const uint32_t lim[] = {VMCS_GUEST_CS_LIMIT, VMCS_GUEST_DS_LIMIT, VMCS_GUEST_ES_LIMIT,
                                   VMCS_GUEST_FS_LIMIT, VMCS_GUEST_GS_LIMIT, VMCS_GUEST_SS_LIMIT};
    static const uint32_t ar[] = {VMCS_GUEST_CS_AR, VMCS_GUEST_DS_AR, VMCS_GUEST_ES_AR,
                                  VMCS_GUEST_FS_AR, VMCS_GUEST_GS_AR, VMCS_GUEST_SS_AR};
    wr(VMCS_CTRL_PIN_BASED, ctrl(HV_VMX_CAP_PINBASED, PIN_BASED_INTR | PIN_BASED_NMI | PIN_BASED_VIRTUAL_NMI));
    wr(VMCS_CTRL_CPU_BASED, ctrl(HV_VMX_CAP_PROCBASED, CPU_BASED_HLT | CPU_BASED_UNCOND_IO |
        CPU_BASED_MSR_BITMAPS | CPU_BASED_TSC_OFFSET | CPU_BASED_SECONDARY_CTLS) &
        ~(uint64_t)CPU_BASED_RDTSC);
    wr(VMCS_CTRL_CPU_BASED2, ctrl(HV_VMX_CAP_PROCBASED2,
        CPU_BASED2_EPT | CPU_BASED2_UNRESTRICTED | CPU_BASED2_VPID));
    wr(VMCS_CTRL_VMENTRY_CONTROLS, ctrl(HV_VMX_CAP_ENTRY, 0));
    wr(VMCS_CTRL_VMEXIT_CONTROLS, ctrl(HV_VMX_CAP_EXIT, 0));
    wr(VMCS_CTRL_EXC_BITMAP, 0xffffffff);
    wr(VMCS_CTRL_CR0_MASK, 0x60000000);
    wr(VMCS_CTRL_CR0_SHADOW, 0);
    wr(VMCS_CTRL_CR4_MASK, 0);
    wr(VMCS_CTRL_CR4_SHADOW, 0);
    for (int i = 0; i < 6; i++) {
        wr(sel[i], i == 0 ? 8 : 16);
        wr(base[i], 0);
        wr(lim[i], 0xffffffff);
        wr(ar[i], i == 0 ? 0xc09b : 0xc093);
    }
    wr(VMCS_GUEST_LDTR, 0);
    wr(VMCS_GUEST_LDTR_BASE, 0);
    wr(VMCS_GUEST_LDTR_LIMIT, 0);
    wr(VMCS_GUEST_LDTR_AR, 0x10000);
    wr(VMCS_GUEST_TR, 0);
    wr(VMCS_GUEST_TR_BASE, 0);
    wr(VMCS_GUEST_TR_LIMIT, 0x67);
    wr(VMCS_GUEST_TR_AR, 0x8b);
    wr(VMCS_GUEST_GDTR_BASE, 0);
    wr(VMCS_GUEST_GDTR_LIMIT, 0);
    wr(VMCS_GUEST_IDTR_BASE, 0);
    wr(VMCS_GUEST_IDTR_LIMIT, 0);
    wr(VMCS_GUEST_CR0, 0x21);
    wr(VMCS_GUEST_CR3, 0);
    wr(VMCS_GUEST_CR4, 0x2000);
    hv_vcpu_write_register(g_vcpu, HV_X86_RIP, CODE);
    hv_vcpu_write_register(g_vcpu, HV_X86_RFLAGS, 0x2);
    hv_vcpu_write_register(g_vcpu, HV_X86_RSP, 0x8000);
}

static void vcpu_make(void) {
    CHECK(hv_vcpu_create(&g_vcpu, HV_VCPU_DEFAULT));
    vcpu_state();
}

static void put32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }

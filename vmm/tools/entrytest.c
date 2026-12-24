// entrytest: which starting states of a vCPU does Hypervisor.framework accept? One VM,
// one vCPU after the other, each runs a single hlt. From hvbench's flat 32-bit state,
// which works, to the 64-bit one of uvm_warm.c.
// Build: clang -O2 -o entrytest entrytest.c -framework Hypervisor
//        codesign -f -s - --entitlements hv.entitlements entrytest
#define main hvbench_main
#include "hvbench.c"
#undef main

#define TABLES 0x4000u
#define HIGH (48ull << 30)

enum {
    CTLS = 1, EFERCTLS = 2, LONG = 4, LOWTABLES = 8, HIGHTABLES = 16, READONLY = 32, SEGS = 64, NOMASK = 128, RDTSCP = 256, PAE32 = 512, CR0FIRST = 1024
};

static const struct { const char *name; int what; } tries[] = {
    {"flat 32-bit", 0},
    {"flat 32-bit, host 64 in exit controls", CTLS},
    {"flat 32-bit, both load EFER", CTLS | EFERCTLS},
    {"PAE paging, 32-bit", CTLS | EFERCTLS | PAE32 | LOWTABLES},
    {"64-bit, no load EFER", CTLS | LONG | LOWTABLES},
    {"64-bit, load EFER", CTLS | EFERCTLS | LONG | LOWTABLES},
    {"64-bit, CR0 written before EFER", CTLS | EFERCTLS | LONG | LOWTABLES | CR0FIRST},
    {"64-bit, data segments unusable", CTLS | EFERCTLS | LONG | LOWTABLES | SEGS},
    {"64-bit, no CR0 mask", CTLS | EFERCTLS | LONG | LOWTABLES | NOMASK},
    {"64-bit, RDTSCP on", CTLS | EFERCTLS | LONG | LOWTABLES | RDTSCP},
    {"64-bit, tables at 48 GB", CTLS | EFERCTLS | LONG | HIGHTABLES},
    {"64-bit, tables at 48 GB, read-only", CTLS | EFERCTLS | LONG | HIGHTABLES | READONLY},
};

static void tables(uint8_t *p, uint64_t at, int pae) {
    uint64_t *t = (uint64_t *)(void *)p;
    memset(p, 0, 3 * PAGE);
    t[0] = (at + PAGE) | 0x23;
    t[512] = (at + 2 * PAGE) | (pae ? 1 : 0x23);
    for (int i = 0; i < 512; i++) t[1024 + i] = (uint64_t)i << 21 | 0xe3;
}

static void state(int w) {
    uint64_t cr3 = 0;
    if (w & (LOWTABLES | HIGHTABLES)) cr3 = w & HIGHTABLES ? HIGH : TABLES;
    if (w & CTLS) wr(VMCS_CTRL_VMEXIT_CONTROLS, ctrl(HV_VMX_CAP_EXIT, 1u << 9 | (w & EFERCTLS ? 1u << 21 : 0)));
    if (w & (EFERCTLS | LONG))
        wr(VMCS_CTRL_VMENTRY_CONTROLS, ctrl(HV_VMX_CAP_ENTRY, (w & LONG ? 1u << 9 : 0) | (w & EFERCTLS ? 1u << 15 : 0)));
    if (w & RDTSCP)
        wr(VMCS_CTRL_CPU_BASED2, ctrl(HV_VMX_CAP_PROCBASED2, CPU_BASED2_EPT | CPU_BASED2_UNRESTRICTED | CPU_BASED2_VPID | 1u << 3));
    if (w & CR0FIRST) wr(VMCS_GUEST_CR0, 0x80000031);
    if (w & LONG) {
        wr(VMCS_GUEST_CS_AR, 0xa09b);
        wr(VMCS_GUEST_IA32_EFER, 0x500);
    }
    if (w & PAE32) {
        wr(VMCS_GUEST_CR3, TABLES + PAGE);
        for (uint32_t i = 0; i < 4; i++) wr(0x280a + 2 * i, i == 0 ? (TABLES + 2 * PAGE) | 1 : 0);
    } else if (cr3) {
        wr(VMCS_GUEST_CR3, cr3);
    }
    if (w & (LONG | PAE32)) {
        wr(VMCS_GUEST_CR4, 0x2020);
        wr(VMCS_GUEST_CR0, 0x80000031);
    }
    if (w & SEGS)
        for (uint32_t ar = VMCS_GUEST_ES_AR; ar <= VMCS_GUEST_GS_AR; ar += 2)
            if (ar != VMCS_GUEST_CS_AR && ar != VMCS_GUEST_SS_AR) wr(ar, 0x10000);
    if (w & NOMASK) wr(VMCS_CTRL_CR0_MASK, 0);
}

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm(20);
    vm_setup();
    uint8_t *high = mmap(NULL, 4 * PAGE, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    tables(high, HIGH, 0);
    for (size_t i = 0; i < sizeof tries / sizeof tries[0]; i++) {
        int w = tries[i].what;
        tables(g_code + TABLES, TABLES, w & PAE32);
        if (w & HIGHTABLES)
            CHECK(hv_vm_map(high, HIGH, 4 * PAGE, HV_MEMORY_READ | HV_MEMORY_EXEC | (w & READONLY ? 0 : HV_MEMORY_WRITE)));
        vcpu_setup();
        state(w);
        hv_vcpu_write_register(g_vcpu, HV_X86_RIP, CODE);
        hv_return_t r = HV_SUCCESS;
        uint64_t why = 0;
        for (int n = 0; n < 50; n++) {
            r = hv_vcpu_run(g_vcpu);
            why = rd(VMCS_RO_EXIT_REASON);
            if (r != HV_SUCCESS || ((why & 0xffff) != VMX_REASON_IRQ && (why & 0xffff) != VMX_REASON_EPT_VIOLATION)) break;
        }
        printf("%-38s %s: run %#x, exit reason %#llx%s, qualification %#llx, instruction error %llu, entry %#llx, exit %#llx, rip %#llx\n",
               tries[i].name, r == HV_SUCCESS && (why & 0xffffffff) == VMX_REASON_HLT ? "ok" : "BAD", (unsigned)r,
               (unsigned long long)why, (why & 0xffff) == VMX_REASON_HLT ? " (hlt)" : "", (unsigned long long)rd(VMCS_RO_EXIT_QUALIFIC),
               (unsigned long long)rd(VMCS_RO_INSTR_ERROR), (unsigned long long)rd(VMCS_CTRL_VMENTRY_CONTROLS),
               (unsigned long long)rd(VMCS_CTRL_VMEXIT_CONTROLS), (unsigned long long)rd(VMCS_GUEST_RIP));
        CHECK(hv_vcpu_destroy(g_vcpu));
        if (w & HIGHTABLES) CHECK(hv_vm_unmap(HIGH, 4 * PAGE));
    }
    CHECK(hv_vm_destroy());
    return 0;
}

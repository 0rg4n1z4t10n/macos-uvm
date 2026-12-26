// vmxcap: report what Hypervisor.framework offers on an Intel host, and time
// the basic costs a VMM pays: VM create, vCPU create, and one VM exit.
// Build: clang -O2 -o vmxcap vmxcap.c -framework Hypervisor
//        codesign -s - --entitlements hv.entitlements vmxcap
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <pthread.h>
#include <unistd.h>

static double now_us(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1000.0;
}

static uint64_t cap2ctrl(uint64_t cap, uint64_t ctrl) {
    return (ctrl | (cap & 0xffffffff)) & (cap >> 32);
}

#define CHECK(x) do { hv_return_t r_ = (x); if (r_ != HV_SUCCESS) { \
    printf("FAIL %s = 0x%x\n", #x, r_); exit(1); } } while (0)

static volatile int g_stop, g_have_vcpu;
static hv_vcpuid_t g_vcpu;

static volatile unsigned long g_exits, g_last_reason;
static volatile int g_done;

static int run_test(void) {
    double t0 = now_us();
    CHECK(hv_vm_create(HV_VM_DEFAULT));
    double t1 = now_us();
    printf("hv_vm_create: %.0f us\n", t1 - t0);

    uint64_t pin, proc, proc2, entry, exitc;
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_PINBASED, &pin));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_PROCBASED, &proc));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_PROCBASED2, &proc2));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_ENTRY, &entry));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_EXIT, &exitc));
    printf("cap pinbased   0x%016llx\n", pin);
    printf("cap procbased  0x%016llx\n", proc);
    printf("cap procbased2 0x%016llx\n", proc2);
    printf("cap entry      0x%016llx\n", entry);
    printf("cap exit       0x%016llx\n", exitc);
    uint64_t p2 = proc2 >> 32;
    printf("procbased2 allowed: virt-apic-access=%d ept=%d rdtscp=%d x2apic=%d vpid=%d "
           "wbinvd-exit=%d unrestricted=%d apic-reg-virt=%d virt-intr-delivery=%d "
           "pause-loop=%d invpcid=%d xsaves=%d tsc-scaling=%d\n",
           !!(p2 & (1 << 0)), !!(p2 & (1 << 1)), !!(p2 & (1 << 3)), !!(p2 & (1 << 4)),
           !!(p2 & (1 << 5)), !!(p2 & (1 << 6)), !!(p2 & (1 << 7)), !!(p2 & (1 << 8)),
           !!(p2 & (1 << 9)), !!(p2 & (1 << 10)), !!(p2 & (1 << 12)), !!(p2 & (1 << 20)),
           !!(p2 & (1 << 25)));
    printf("pinbased allowed: preemption-timer=%d posted-intr=%d\n",
           !!((pin >> 32) & (1 << 6)), !!((pin >> 32) & (1 << 7)));

    // One page of real-mode guest code: 65535 x "out 0xe9, al", then hlt.
    size_t memsz = 1 << 20;
    uint8_t *mem = mmap(NULL, memsz, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    const uint8_t code[] = {0xB9, 0xFF, 0xFF, 0xE6, 0xE9, 0xE2, 0xFC, 0xF4};
    memcpy(mem, code, sizeof code);
    CHECK(hv_vm_map(mem, 0, memsz, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));

    hv_vcpuid_t vcpu;
    double t2 = now_us();
    CHECK(hv_vcpu_create(&vcpu, HV_VCPU_DEFAULT));
    g_vcpu = vcpu; g_have_vcpu = 1;
    double t3 = now_us();
    printf("hv_vcpu_create: %.0f us\n", t3 - t2);

    if (!(p2 & (1 << 7))) {
        printf("unrestricted guest not offered: real-mode firmware needs emulation\n");
        return 0;
    }
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_PIN_BASED, cap2ctrl(pin, 0));
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CPU_BASED,
        cap2ctrl(proc, CPU_BASED_HLT | CPU_BASED_UNCOND_IO | CPU_BASED_SECONDARY_CTLS));
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CPU_BASED2, cap2ctrl(proc2, CPU_BASED2_UNRESTRICTED));
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_VMENTRY_CONTROLS, cap2ctrl(entry, 0));
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_VMEXIT_CONTROLS, cap2ctrl(exitc, 0));
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_EXC_BITMAP, 0xffffffff);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CR0_MASK, 0x60000000);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CR0_SHADOW, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CR4_MASK, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CR4_SHADOW, 0);
    static const uint32_t sel[] = {VMCS_GUEST_CS, VMCS_GUEST_DS, VMCS_GUEST_ES,
                                   VMCS_GUEST_FS, VMCS_GUEST_GS, VMCS_GUEST_SS};
    static const uint32_t base[] = {VMCS_GUEST_CS_BASE, VMCS_GUEST_DS_BASE, VMCS_GUEST_ES_BASE,
                                    VMCS_GUEST_FS_BASE, VMCS_GUEST_GS_BASE, VMCS_GUEST_SS_BASE};
    static const uint32_t lim[] = {VMCS_GUEST_CS_LIMIT, VMCS_GUEST_DS_LIMIT, VMCS_GUEST_ES_LIMIT,
                                   VMCS_GUEST_FS_LIMIT, VMCS_GUEST_GS_LIMIT, VMCS_GUEST_SS_LIMIT};
    static const uint32_t ar[] = {VMCS_GUEST_CS_AR, VMCS_GUEST_DS_AR, VMCS_GUEST_ES_AR,
                                  VMCS_GUEST_FS_AR, VMCS_GUEST_GS_AR, VMCS_GUEST_SS_AR};
    for (int i = 0; i < 6; i++) {
        hv_vmx_vcpu_write_vmcs(vcpu, sel[i], 0);
        hv_vmx_vcpu_write_vmcs(vcpu, base[i], 0);
        hv_vmx_vcpu_write_vmcs(vcpu, lim[i], 0xffff);
        hv_vmx_vcpu_write_vmcs(vcpu, ar[i], i == 0 ? 0x9b : 0x93);
    }
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_LDTR, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_LDTR_BASE, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_LDTR_LIMIT, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_LDTR_AR, 0x10000);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_TR, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_TR_BASE, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_TR_LIMIT, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_TR_AR, 0x83);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_GDTR_BASE, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_GDTR_LIMIT, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_IDTR_BASE, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_IDTR_LIMIT, 0xffff);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_CR0, 0x20);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_CR3, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_CR4, 0x2000);
    hv_vcpu_write_register(vcpu, HV_X86_RIP, 0);
    hv_vcpu_write_register(vcpu, HV_X86_RFLAGS, 0x2);
    hv_vcpu_write_register(vcpu, HV_X86_RSP, 0);

    unsigned long exits = 0, io = 0;
    double t4 = now_us();
    for (;;) {
        hv_return_t r = hv_vcpu_run(vcpu);
        if (r != HV_SUCCESS) { printf("hv_vcpu_run failed 0x%x\n", r); return 1; }
        if (g_stop) { printf("stopped by main thread\n"); return 3; }
        exits++; g_exits = exits;
        uint64_t reason, len, rip;
        hv_vmx_vcpu_read_vmcs(vcpu, VMCS_RO_EXIT_REASON, &reason);
        reason &= 0xffff; g_last_reason = reason;
        if (reason == VMX_REASON_IO) {
            io++;
            hv_vmx_vcpu_read_vmcs(vcpu, VMCS_RO_VMEXIT_INSTR_LEN, &len);
            hv_vcpu_read_register(vcpu, HV_X86_RIP, &rip);
            hv_vcpu_write_register(vcpu, HV_X86_RIP, rip + len);
            continue;
        }
        if (reason == VMX_REASON_HLT) break;
        if (exits > 1000000) {
            printf("gave up after %lu exits (last reason %llu, io %lu)\n", exits, reason, io);
            return 1;
        }
        if (reason == VMX_REASON_IRQ || reason == VMX_REASON_EPT_VIOLATION) {
            if (reason == VMX_REASON_EPT_VIOLATION && exits < 4) {
                uint64_t gpa; hv_vmx_vcpu_read_vmcs(vcpu, VMCS_GUEST_PHYSICAL_ADDRESS, &gpa);
                printf("EPT violation at gpa 0x%llx\n", gpa);
            }
            continue;
        }
        printf("unexpected exit reason %llu after %lu exits\n", reason, exits);
        return 1;
    }
    double t5 = now_us();
    printf("io exits: %lu in %.0f us = %.2f us per exit (total exits %lu)\n",
           io, t5 - t4, (t5 - t4) / (double)io, exits);
    return 0;
}

static void *worker(void *arg) {
    (void)arg;
    int rc = run_test();
    fflush(stdout);
    g_done = 1;
    _exit(rc);
}

int main(void) {
    // Hypervisor.framework runs a vCPU on the thread that made it; keep the
    // main thread free to give up if the guest never comes back.
    pthread_t t;
    pthread_create(&t, NULL, worker, NULL);
    for (int i = 0; i < 100 && !g_done; i++) usleep(100000);
    printf("vCPU did not finish within 10 s: %lu exits, last reason %lu\n", g_exits, g_last_reason);
    fflush(stdout);
    // A process with a vCPU inside hv_vcpu_run can survive SIGKILL; kick it out first.
    g_stop = 1;
    if (g_have_vcpu) hv_vcpu_interrupt((hv_vcpuid_t *)&g_vcpu, 1);
    for (int i = 0; i < 30 && !g_done; i++) usleep(100000);
    _exit(3);
}

// epttouch MODE RUN [MIB]: what the first touch of guest memory costs under
// Hypervisor.framework. A 32-bit guest writes one word to each 4 KiB page.
// MODE: plain, prefault (host writes each page first), wire (mlock), super
// (2 MiB host pages), RUN: run (hv_vcpu_run) or until (hv_vcpu_run_until).
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <pthread.h>
#include <unistd.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <mach/vm_statistics.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

static double now_us(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1000.0;
}
static uint64_t cap2ctrl(uint64_t cap, uint64_t ctrl) { return (ctrl | (cap & 0xffffffff)) & (cap >> 32); }
#define CHECK(x) do { hv_return_t r_ = (x); if (r_ != HV_SUCCESS) { printf("FAIL %s = 0x%x\n", #x, r_); exit(1); } } while (0)

static hv_vcpuid_t vcpu;
static volatile int stop, ready;
// A process with a vCPU inside hv_vcpu_run can survive SIGKILL: kick it out.
static void *watchdog(void *arg) {
    (void)arg;
    sleep(40); stop = 1;
    printf("gave up after 40 s\n");
    for (int i = 0; i < 50; i++) { if (ready) hv_vcpu_interrupt(&vcpu, 1); usleep(100000); }
    _exit(3);
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "plain", *how = argc > 2 ? argv[2] : "run";
    setvbuf(stdout, NULL, _IOLBF, 0);
    pthread_t w; pthread_create(&w, NULL, watchdog, NULL);
    size_t mib = argc > 3 ? atoi(argv[3]) : 512, memsz = (mib + 4) << 20;
    uint32_t end = (uint32_t)memsz;
    uint8_t *mem;
    if (!strcmp(mode, "super")) {
        mach_vm_address_t a = 0;
        kern_return_t kr = mach_vm_allocate(mach_task_self(), &a, memsz, VM_FLAGS_ANYWHERE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
        if (kr) { printf("super: allocation failed: %s\n", mach_error_string(kr)); return 1; }
        mem = (uint8_t *)a;
    } else mem = mmap(NULL, memsz, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    double t0 = now_us();
    if (!strcmp(mode, "prefault")) for (size_t i = 0; i < memsz; i += 4096) mem[i] = 1;
    if (!strcmp(mode, "wire") && mlock(mem, memsz)) perror("mlock");
    double host = now_us() - t0;
    uint8_t code[] = {0xBF, 0, 0, 0x40, 0, 0x89, 0x07, 0x81, 0xC7, 0, 0x10, 0, 0, 0x81, 0xFF, 0, 0, 0, 0, 0x72, 0xF0, 0xF4};
    memcpy(code + 15, &end, 4); memcpy(mem, code, sizeof code);
    CHECK(hv_vm_create(HV_VM_DEFAULT));
    t0 = now_us();
    CHECK(hv_vm_map(mem, 0, memsz, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    double map = now_us() - t0;
    uint64_t pin, proc, proc2, entry, exitc;
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_PINBASED, &pin));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_PROCBASED, &proc));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_PROCBASED2, &proc2));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_ENTRY, &entry));
    CHECK(hv_vmx_read_capability(HV_VMX_CAP_EXIT, &exitc));
    CHECK(hv_vcpu_create(&vcpu, HV_VCPU_DEFAULT)); ready = 1;
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_PIN_BASED, cap2ctrl(pin, 0));
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_CTRL_CPU_BASED,
        cap2ctrl(proc, CPU_BASED_HLT | CPU_BASED_SECONDARY_CTLS));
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
        hv_vmx_vcpu_write_vmcs(vcpu, lim[i], 0xffffffff);
        hv_vmx_vcpu_write_vmcs(vcpu, ar[i], i == 0 ? 0xc09b : 0xc093);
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
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_CR0, 0x21);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_CR3, 0);
    hv_vmx_vcpu_write_vmcs(vcpu, VMCS_GUEST_CR4, 0x2000);
    hv_vcpu_write_register(vcpu, HV_X86_RIP, 0);
    hv_vcpu_write_register(vcpu, HV_X86_RFLAGS, 0x2);
    hv_vcpu_write_register(vcpu, HV_X86_RSP, 0);

    for (int pass = 0; pass < 2; pass++) {
        unsigned long exits = 0, ept = 0;
        hv_vcpu_write_register(vcpu, HV_X86_RIP, 0);
        double t = now_us();
        for (;;) {
            CHECK(!strcmp(how, "until") ? hv_vcpu_run_until(vcpu, HV_DEADLINE_FOREVER) : hv_vcpu_run(vcpu));
            uint64_t reason; hv_vmx_vcpu_read_vmcs(vcpu, VMCS_RO_EXIT_REASON, &reason); reason &= 0xffff;
            exits++;
            if (stop) { printf("stopped: %lu exits, %lu for memory, last reason %llu\n", exits, ept, reason); hv_vcpu_destroy(vcpu); _exit(3); }
            if (reason == VMX_REASON_HLT) break;
            if (reason == VMX_REASON_EPT_VIOLATION) { ept++; continue; }
            if (reason != VMX_REASON_IRQ) { printf("exit reason %llu\n", reason); return 1; }
        }
        t = now_us() - t;
        printf("%s %s %zu MiB pass %d: %.0f ms, %.1f us a page, %lu exits, %lu for memory (host touch %.0f ms, map %.0f ms)\n",
               mode, how, mib, pass + 1, t / 1000, t / (mib * 256.0), exits, ept, host / 1000, map / 1000);
    }
    hv_vcpu_destroy(vcpu); hv_vm_destroy();
    _exit(0);
}

// hvbench: what a first touch of guest memory and one VM exit cost on this
// host, for each way uvm-vmm could back guest RAM and run a vCPU.
// Build: clang -O2 -o hvbench hvbench.c -framework Hypervisor
//        codesign -f -s - --entitlements hv.entitlements hvbench
// Run:   ./hvbench [-m MB] [-n EXITS] [-t SECONDS] [-b BACKING] [-r run|until] [mem|par|exit|vmcs|kick]...
// Every row runs in its own process, and each gives up after SECONDS.
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

#define PAGE 4096ull
#define MB (1ull << 20)
#define CODE 0x1000u
#define RAM_GPA 0x10000000u

static double now_us(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1000.0;
}

#define CHECK(x) do { hv_return_t r_ = (x); if (r_ != HV_SUCCESS) { \
    printf("FAIL %s = 0x%x\n", #x, (unsigned)r_); fflush(stdout); _exit(1); } } while (0)

static __thread hv_vcpuid_t g_vcpu;
static __thread uint32_t g_start = CODE;
static hv_vcpuid_t g_first; // for threads that have no vCPU
static volatile int g_have_vcpu, g_stop, g_done;
static volatile unsigned long g_exits;
static volatile unsigned g_reason;
static uint8_t *g_code;

typedef hv_return_t (*run_fn)(hv_vcpuid_t);
static hv_return_t run_old(hv_vcpuid_t v) { return hv_vcpu_run(v); }
static hv_return_t run_until(hv_vcpuid_t v) { return hv_vcpu_run_until(v, HV_DEADLINE_FOREVER); }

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
static void vcpu_setup(void) {
    static const uint32_t sel[] = {VMCS_GUEST_CS, VMCS_GUEST_DS, VMCS_GUEST_ES,
                                   VMCS_GUEST_FS, VMCS_GUEST_GS, VMCS_GUEST_SS};
    static const uint32_t base[] = {VMCS_GUEST_CS_BASE, VMCS_GUEST_DS_BASE, VMCS_GUEST_ES_BASE,
                                    VMCS_GUEST_FS_BASE, VMCS_GUEST_GS_BASE, VMCS_GUEST_SS_BASE};
    static const uint32_t lim[] = {VMCS_GUEST_CS_LIMIT, VMCS_GUEST_DS_LIMIT, VMCS_GUEST_ES_LIMIT,
                                   VMCS_GUEST_FS_LIMIT, VMCS_GUEST_GS_LIMIT, VMCS_GUEST_SS_LIMIT};
    static const uint32_t ar[] = {VMCS_GUEST_CS_AR, VMCS_GUEST_DS_AR, VMCS_GUEST_ES_AR,
                                  VMCS_GUEST_FS_AR, VMCS_GUEST_GS_AR, VMCS_GUEST_SS_AR};
    CHECK(hv_vcpu_create(&g_vcpu, HV_VCPU_DEFAULT));
    if (!g_have_vcpu) g_first = g_vcpu;
    g_have_vcpu = 1;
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
    hv_vcpu_write_register(g_vcpu, HV_X86_RIP, g_start);
    hv_vcpu_write_register(g_vcpu, HV_X86_RFLAGS, 0x2);
    hv_vcpu_write_register(g_vcpu, HV_X86_RSP, 0x8000);
}

static void put32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }

enum { READ_BARE, READ_AFTER, READ_BEFORE };
struct counts { unsigned long total, ept, irq, insn; };

// Runs from CODE until the guest's HLT. READ_BEFORE does the 13 VMCS reads,
// one RAX read and one RIP write that uvm-vmm did per I/O exit, READ_AFTER
// the four that are left, READ_BARE only the exit reason and RIP.
static struct counts drive(run_fn run, int reads) {
    static volatile uint64_t sink;
    struct counts c = {0, 0, 0, 0};
    hv_vcpu_write_register(g_vcpu, HV_X86_RIP, g_start);
    for (;;) {
        hv_return_t r = run(g_vcpu);
        if (g_stop) _exit(3);
        if (r != HV_SUCCESS) { printf("run failed 0x%x\n", (unsigned)r); fflush(stdout); _exit(1); }
        uint64_t rip = 0, len = 2, reason;
        g_exits = ++c.total;
        if (reads == READ_BARE) {
            reason = rd(VMCS_RO_EXIT_REASON) & 0xffff;
        } else {
            rip = rd(VMCS_GUEST_RIP);
            len = rd(VMCS_RO_VMEXIT_INSTR_LEN);
            reason = rd(VMCS_RO_EXIT_REASON) & 0xffff;
            sink += rd(VMCS_RO_EXIT_QUALIFIC);
        }
        g_reason = (unsigned)reason;
        if (reads == READ_BEFORE)
            sink += rd(VMCS_RO_IDT_VECTOR_INFO) + rd(VMCS_GUEST_CS_BASE) + rd(VMCS_GUEST_CS) +
                    rd(VMCS_GUEST_CR0) + rd(VMCS_GUEST_RFLAGS) + rd(VMCS_GUEST_ACTIVITY_STATE) +
                    rd(VMCS_GUEST_INTERRUPTIBILITY) + rd(VMCS_GUEST_INTERRUPTIBILITY) + rd(VMCS_GUEST_RIP);
        switch (reason) {
        case VMX_REASON_HLT: return c;
        case VMX_REASON_EPT_VIOLATION: c.ept++; continue;
        case VMX_REASON_IRQ: c.irq++; continue;
        case VMX_REASON_IO: case VMX_REASON_CPUID: break;
        default:
            printf("unexpected exit %llu, rip 0x%llx, qualification 0x%llx\n", (unsigned long long)reason,
                   (unsigned long long)rd(VMCS_GUEST_RIP), (unsigned long long)rd(VMCS_RO_EXIT_QUALIFIC));
            fflush(stdout);
            _exit(1);
        }
        c.insn++;
        if (reads == READ_BARE) {
            hv_vcpu_read_register(g_vcpu, HV_X86_RIP, &rip);
            hv_vcpu_write_register(g_vcpu, HV_X86_RIP, rip + len);
        } else {
            uint64_t rax = 0;
            hv_vcpu_read_register(g_vcpu, HV_X86_RAX, &rax);
            sink += rax;
            wr(VMCS_GUEST_RIP, rip + len);
        }
    }
}

// mov edi, address; mov ecx, pages; 1: mov [edi], edi; add edi, 4096; dec ecx; jnz 1b; hlt
static const uint8_t touch_code[] = {0xbf, 0, 0, 0, 0, 0xb9, 0, 0, 0, 0,
                                     0x89, 0x3f, 0x81, 0xc7, 0x00, 0x10, 0x00, 0x00, 0x49, 0x75, 0xf5, 0xf4};

struct span { uint8_t *p; size_t n; };

static void *touch(void *arg) {
    struct span *s = arg;
    for (size_t o = 0; o < s->n; o += PAGE)
        __asm__ __volatile__("lock; orb $0, %0" : "+m"(s->p[o]) : : "cc");
    return NULL;
}

static void prefault(uint8_t *p, size_t n, int threads) {
    pthread_t t[8];
    struct span s[8];
    size_t each = n / (size_t)threads;
    for (int i = 0; i < threads; i++) {
        s[i].p = p + (size_t)i * each;
        s[i].n = each;
        pthread_create(&t[i], NULL, touch, &s[i]);
    }
    for (int i = 0; i < threads; i++) pthread_join(t[i], NULL);
}

static const char *const backings[] = {"valloc", "touched1", "touched4", "touched4-late", "mlock", "superpage", "superpage-32M", "file"};

static int test_mem(const char *backing, const char *run_name, size_t mb) {
    run_fn run = strcmp(run_name, "until") ? run_old : run_until;
    size_t n = mb * MB;
    uint8_t *p = NULL;
    vm_setup();
    double t0 = now_us();
    if (!strcmp(backing, "valloc")) {
        p = valloc(n);
    } else if (!strcmp(backing, "superpage")) {
        mach_vm_address_t a = 0;
        kern_return_t kr = mach_vm_allocate(mach_task_self(), &a, n, VM_FLAGS_ANYWHERE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
        if (kr != KERN_SUCCESS) {
            printf("%-14s %-6s mach_vm_allocate: %d (%s) after %.1f ms\n", backing, run_name, kr,
                   mach_error_string(kr), (now_us() - t0) / 1000);
            return 1;
        }
        p = (uint8_t *)a;
    } else if (!strcmp(backing, "file")) {
        char path[] = "/tmp/hvbench.XXXXXX";
        int fd = mkstemp(path);
        if (fd < 0 || unlink(path) || ftruncate(fd, (off_t)n)) { printf("%s: %s\n", path, strerror(errno)); return 1; }
        p = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    } else {
        p = mmap(NULL, n + 2 * MB, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    }
    if (p == NULL || p == MAP_FAILED) { printf("%-14s %-6s no memory: %s\n", backing, run_name, strerror(errno)); return 1; }
    if (!strcmp(backing, "touched1")) prefault(p, n, 1);
    if (!strcmp(backing, "touched4")) prefault(p, n, 4);
    if (!strcmp(backing, "mlock") && mlock(p, n)) { printf("%-14s %-6s mlock: %s\n", backing, run_name, strerror(errno)); return 1; }
    double t1 = now_us();
    hv_return_t r = HV_SUCCESS;
    size_t super = 0;
    if (!strcmp(backing, "superpage-32M")) {
        p = (uint8_t *)(((uintptr_t)p + 2 * MB - 1) & ~(uintptr_t)(2 * MB - 1));
        for (; super + 32 * MB <= n && r == HV_SUCCESS; super += 32 * MB) {
            mach_vm_address_t a = (mach_vm_address_t)(p + super);
            kern_return_t kr = mach_vm_allocate(mach_task_self(), &a, 32 * MB,
                VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
            if (kr != KERN_SUCCESS) {
                printf("%-14s %-6s mach_vm_allocate: %d (%s) after %zu MB, %.1f ms\n", backing, run_name, kr,
                       mach_error_string(kr), super >> 20, (now_us() - t0) / 1000);
                return 1;
            }
            r = hv_vm_map(p + super, RAM_GPA + super, 32 * MB, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC);
        }
    }
    if (r == HV_SUCCESS && super < n) r = hv_vm_map(p + super, RAM_GPA + super, n - super,
        HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC);
    if (r != HV_SUCCESS) { printf("%-14s %-6s hv_vm_map failed 0x%x\n", backing, run_name, (unsigned)r); return 1; }
    double t2 = now_us();
    if (!strcmp(backing, "touched4-late")) prefault(p, n, 4);
    double t3 = now_us();
    vcpu_setup();

    memcpy(g_code + CODE, touch_code, sizeof touch_code);
    put32(g_code + CODE + 1, RAM_GPA);
    put32(g_code + CODE + 6, (uint32_t)(n / PAGE));
    double t4 = now_us();
    struct counts c = drive(run, READ_BARE);
    double t5 = now_us();
    uint32_t first, last;
    memcpy(&first, p, 4);
    memcpy(&last, p + n - PAGE, 4);
    double t6 = now_us();
    struct counts c2 = drive(run, READ_BARE);
    double t7 = now_us();
    printf("%-14s %-6s %9.1f %8.1f %9.1f %8lu %8lu %6lu %8.3f %9.1f %6lu%s\n", backing, run_name,
           (t3 - t0) / 1000, (t2 - t1) / 1000, (t5 - t4) / 1000, c.total, c.ept, c.irq,
           (t5 - t4) / (double)(n / PAGE), (t7 - t6) / 1000, c2.total,
           first == RAM_GPA && last == RAM_GPA + (uint32_t)(n - PAGE) ? "" : "  WRONG CONTENTS");
    return 0;
}

struct lane { run_fn run; uint32_t start, gpa; size_t pages; double us; };
static int g_ready, g_go;

static void *lane(void *arg) {
    struct lane *l = arg;
    g_start = l->start;
    vcpu_setup();
    __sync_fetch_and_add(&g_ready, 1);
    while (!__sync_fetch_and_add(&g_go, 0)) usleep(100);
    double t = now_us();
    drive(l->run, READ_BARE);
    l->us = now_us() - t;
    return NULL;
}

// Several vCPUs of one VM write their own part of the memory at the same time.
static int test_par(const char *run_name, int vcpus, size_t mb) {
    struct lane l[8];
    pthread_t t[8];
    size_t n = mb * MB, each = n / (size_t)vcpus / PAGE;
    vm_setup();
    uint8_t *p = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (p == MAP_FAILED) { printf("mmap: %s\n", strerror(errno)); return 1; }
    CHECK(hv_vm_map(p, RAM_GPA, n, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    for (int i = 0; i < vcpus; i++) {
        l[i].run = strcmp(run_name, "until") ? run_old : run_until;
        l[i].start = CODE + 0x40 * (uint32_t)i;
        l[i].gpa = RAM_GPA + (uint32_t)((size_t)i * each * PAGE);
        l[i].pages = each;
        memcpy(g_code + l[i].start, touch_code, sizeof touch_code);
        put32(g_code + l[i].start + 1, l[i].gpa);
        put32(g_code + l[i].start + 6, (uint32_t)each);
        pthread_create(&t[i], NULL, lane, &l[i]);
    }
    while (__sync_fetch_and_add(&g_ready, 0) < vcpus) usleep(100);
    double t0 = now_us();
    __sync_fetch_and_add(&g_go, 1);
    double slowest = 0;
    for (int i = 0; i < vcpus; i++) {
        pthread_join(t[i], NULL);
        if (l[i].us > slowest) slowest = l[i].us;
    }
    double us = now_us() - t0;
    printf("%-6s %5d %9.1f %12.3f %14.0f %9.0f\n", run_name, vcpus, us / 1000, slowest / (double)each,
           (double)each * vcpus / us * 1e6, (double)each * vcpus * 4 / 1024 / us * 1e6);
    return 0;
}

static int test_exit(const char *insn, const char *run_name, const char *reads_name, uint32_t n) {
    run_fn run = strcmp(run_name, "until") ? run_old : run_until;
    int reads = !strcmp(reads_name, "bare") ? READ_BARE : !strcmp(reads_name, "after") ? READ_AFTER : READ_BEFORE;
    // mov esi, n; 1: <insn>; dec esi; jnz 1b; hlt
    static const uint8_t out[] = {0xbe, 0, 0, 0, 0, 0xe6, 0xe9, 0x4e, 0x75, 0xfb, 0xf4};
    static const uint8_t cpuid[] = {0xbe, 0, 0, 0, 0, 0x31, 0xc0, 0x0f, 0xa2, 0x4e, 0x75, 0xf9, 0xf4};
    static const uint8_t rdtsc[] = {0xbe, 0, 0, 0, 0, 0x0f, 0x31, 0x4e, 0x75, 0xfb, 0xf4};
    vm_setup();
    vcpu_setup();
    if (!strcmp(insn, "out")) memcpy(g_code + CODE, out, sizeof out);
    else if (!strcmp(insn, "cpuid")) memcpy(g_code + CODE, cpuid, sizeof cpuid);
    else memcpy(g_code + CODE, rdtsc, sizeof rdtsc);
    put32(g_code + CODE + 1, n);
    double t0 = now_us();
    struct counts c = drive(run, reads);
    double t1 = now_us();
    printf("%-14s %-6s %-7s %9u %9.1f %9lu %6lu %8.3f\n", insn, run_name, reads_name, n, (t1 - t0) / 1000,
           c.insn, c.total - c.insn - 1, (t1 - t0) / n);
    return 0;
}

static int test_vmcs(void) {
    static const struct { const char *name; uint32_t field; } f[] = {
        {"exit reason", VMCS_RO_EXIT_REASON}, {"qualification", VMCS_RO_EXIT_QUALIFIC},
        {"instr length", VMCS_RO_VMEXIT_INSTR_LEN}, {"idt vectoring", VMCS_RO_IDT_VECTOR_INFO},
        {"guest phys", VMCS_GUEST_PHYSICAL_ADDRESS}, {"rip", VMCS_GUEST_RIP}, {"rflags", VMCS_GUEST_RFLAGS},
        {"interruptib.", VMCS_GUEST_INTERRUPTIBILITY}, {"activity", VMCS_GUEST_ACTIVITY_STATE},
        {"cs base", VMCS_GUEST_CS_BASE}, {"cs ar", VMCS_GUEST_CS_AR}, {"cr0", VMCS_GUEST_CR0},
        {"cr3", VMCS_GUEST_CR3}, {"efer", VMCS_GUEST_IA32_EFER},
    };
    enum { N = 20000 };
    uint64_t v = 0;
    vm_setup();
    vcpu_setup();
    g_code[CODE] = 0xf4;
    drive(run_old, READ_BARE);
    for (size_t i = 0; i < sizeof f / sizeof f[0]; i++) {
        double t0 = now_us();
        for (int k = 0; k < N; k++) hv_vmx_vcpu_read_vmcs(g_vcpu, f[i].field, &v);
        printf("read  %-14s %8.4f us\n", f[i].name, (now_us() - t0) / N);
    }
    v = rd(VMCS_GUEST_RIP);
    double t0 = now_us();
    for (int k = 0; k < N; k++) hv_vmx_vcpu_write_vmcs(g_vcpu, VMCS_GUEST_RIP, v);
    double t1 = now_us();
    for (int k = 0; k < N; k++) hv_vcpu_read_register(g_vcpu, HV_X86_RAX, &v);
    double t2 = now_us();
    for (int k = 0; k < N; k++) hv_vcpu_write_register(g_vcpu, HV_X86_RAX, v);
    double t3 = now_us();
    printf("write %-14s %8.4f us\nread  %-14s %8.4f us\nwrite %-14s %8.4f us\n",
           "rip", (t1 - t0) / N, "rax (register)", (t2 - t1) / N, "rax (register)", (t3 - t2) / N);
    return 0;
}

enum { KICKS = 200 };
static volatile int g_round, g_kicked;
static volatile double g_kick_t;

static void *kicker(void *arg) {
    (void)arg;
    for (int i = 1; i <= KICKS + 2; i++) {
        while (g_round != i) usleep(50);
        usleep(i == 1 ? 1000000 : i == 2 ? 300000 : 500);
        g_kick_t = now_us();
        g_kicked = i;
        hv_vcpu_interrupt(&g_first, 1);
    }
    return NULL;
}

// Does hv_vcpu_interrupt() on a vCPU that is not running yet end its next run
// at once? uvm-vmm with UVM_VMM_RUN_UNTIL=1 wants that. Then: how long a kick
// takes, and how often a run comes back without being asked to.
static int test_kick(const char *run_name) {
    run_fn run = strcmp(run_name, "until") ? run_old : run_until;
    static const uint8_t code[] = {0xe6, 0xe9, 0xeb, 0xfe};
    pthread_t t;
    vm_setup();
    vcpu_setup();
    memcpy(g_code + CODE, code, sizeof code);
    do {
        CHECK(run(g_vcpu));
        if (g_stop) _exit(3);
    } while ((rd(VMCS_RO_EXIT_REASON) & 0xffff) != VMX_REASON_IO);
    hv_vcpu_write_register(g_vcpu, HV_X86_RIP, CODE + 2);
    pthread_create(&t, NULL, kicker, NULL);

    g_round = 1;
    CHECK(hv_vcpu_interrupt(&g_vcpu, 1));
    double t0 = now_us();
    CHECK(run(g_vcpu));
    double t1 = now_us();
    printf("%-6s kick before the run: back after %.1f us (%s), exit reason %llu, irq info 0x%llx, rip %s\n", run_name,
           t1 - t0, g_kicked ? "NOT latched, needed a second kick" : run == run_until ? "latched" : "latched or spurious", (unsigned long long)rd(VMCS_RO_EXIT_REASON),
           (unsigned long long)rd(VMCS_RO_VMEXIT_IRQ_INFO), rd(VMCS_GUEST_RIP) == CODE + 2 ? "ok" : "MOVED");
    while (g_kicked < 1) usleep(1000);

    unsigned long returns = 0;
    double sum = 0, worst = 0;
    for (int i = 2; i <= KICKS + 2; i++) {
        g_round = i;
        t0 = now_us();
        do {
            CHECK(run(g_vcpu));
            if (g_stop) _exit(3);
            if (i == 2) returns++;
        } while (g_kicked != i);
        t1 = now_us();
        if (i == 2) {
            printf("%-6s %lu returns in %.0f ms of a guest that never exits\n", run_name, returns, (t1 - t0) / 1000);
            continue;
        }
        double lat = t1 - g_kick_t;
        sum += lat;
        if (lat > worst) worst = lat;
    }
    printf("%-6s kick a running guest: %.1f us on average, %.1f us at worst (%d kicks)\n", run_name, sum / KICKS, worst, KICKS);
    return 0;
}

static int g_argc;
static char **g_argv;

static void *child(void *arg) {
    (void)arg;
    const char *what = g_argv[3];
    int rc = 2;
    if (!strcmp(what, "mem") && g_argc == 7)
        rc = test_mem(g_argv[4], g_argv[5], (size_t)strtoul(g_argv[6], NULL, 10));
    else if (!strcmp(what, "exit") && g_argc == 8)
        rc = test_exit(g_argv[4], g_argv[5], g_argv[6], (uint32_t)strtoul(g_argv[7], NULL, 10));
    else if (!strcmp(what, "par") && g_argc == 7)
        rc = test_par(g_argv[4], atoi(g_argv[5]), (size_t)strtoul(g_argv[6], NULL, 10));
    else if (!strcmp(what, "vmcs"))
        rc = test_vmcs();
    else if (!strcmp(what, "kick") && g_argc == 5)
        rc = test_kick(g_argv[4]);
    fflush(stdout);
    g_done = 1;
    _exit(rc);
}

// hv_vcpu_run() blocks its thread, so the vCPU gets a thread of its own and
// the main one ends the process if the guest never comes back.
static int child_main(void) {
    pthread_t t;
    int secs = atoi(g_argv[2]);
    pthread_create(&t, NULL, child, NULL);
    for (int i = 0; i < secs * 100; i++) usleep(10000);
    printf("gave up after %d s: %lu exits, last reason %u (%s)\n", secs, g_exits, g_reason, g_argv[3]);
    fflush(stdout);
    g_stop = 1;
    for (int i = 0; i < 20; i++) {
        if (g_have_vcpu) hv_vcpu_interrupt(&g_first, 1);
        usleep(100000);
    }
    _exit(3);
}

static char g_self[PATH_MAX];
static char g_secs[16];

static void spawn(const char *a, const char *b, const char *c, const char *d, const char *e) {
    char *av[] = {g_self, "--child", g_secs, (char *)a, (char *)b, (char *)c, (char *)d, (char *)e, NULL};
    pid_t pid;
    int st;
    fflush(stdout);
    int err = posix_spawn(&pid, g_self, NULL, NULL, av, environ);
    if (err) { printf("spawn: %s\n", strerror(err)); return; }
    for (int i = 0; i < (atoi(g_secs) + 5) * 200; i++) {
        pid_t r = waitpid(pid, &st, WNOHANG);
        if (r == pid) {
            if (WIFSIGNALED(st)) printf("%s %s %s: killed by signal %d\n", a, b ? b : "", c ? c : "", WTERMSIG(st));
            return;
        }
        if (r < 0 && errno != EINTR) return;
        usleep(5000);
    }
    kill(pid, SIGKILL);
    printf("%s %s %s: stuck, left behind as pid %d\n", a, b ? b : "", c ? c : "", (int)pid);
}

int main(int argc, char **argv) {
    static const char *const runs[] = {"run", "until"};
    unsigned long mb = 512, n = 100000;
    int secs = 30, c, all;
    const char *only_backing = NULL, *only_run = NULL;
    uint32_t len = sizeof g_self;
    if (argc >= 4 && !strcmp(argv[1], "--child")) {
        g_argc = argc;
        g_argv = argv;
        return child_main();
    }
    while ((c = getopt(argc, argv, "m:n:t:b:r:")) != -1) {
        if (c == 'm') mb = strtoul(optarg, NULL, 10);
        else if (c == 'n') n = strtoul(optarg, NULL, 10);
        else if (c == 't') secs = atoi(optarg);
        else if (c == 'b') only_backing = optarg;
        else if (c == 'r') only_run = optarg;
        else { fprintf(stderr, "usage: hvbench [-m MB] [-n EXITS] [-t SECONDS] [-b BACKING] [-r run|until] [mem|par|exit|vmcs|kick]...\n"); return 2; }
    }
    mb = (mb + 1) & ~1ul;
    if (mb < 2 || mb > 2048 || n < 1 || n > 100000000 || secs < 1) { fprintf(stderr, "hvbench: MB is 2 to 2048, EXITS 1 to 1e8\n"); return 2; }
    if (_NSGetExecutablePath(g_self, &len)) { fprintf(stderr, "hvbench: path too long\n"); return 2; }
    snprintf(g_secs, sizeof g_secs, "%d", secs);
    all = optind == argc;
    int mem = all, par = all, ex = all, vmcs = all, kick = all;
    for (int i = optind; i < argc; i++) {
        mem |= !strcmp(argv[i], "mem");
        par |= !strcmp(argv[i], "par");
        ex |= !strcmp(argv[i], "exit");
        vmcs |= !strcmp(argv[i], "vmcs");
        kick |= !strcmp(argv[i], "kick");
    }
    char num[16];
    if (mem) {
        printf("\nfirst write to each 4 KB page of %lu MB (again = a second pass over the same pages)\n", mb);
        printf("%-14s %-6s %9s %8s %9s %8s %8s %6s %8s %9s %6s\n", "backing", "call", "setup ms", "map ms",
               "guest ms", "exits", "ept", "irq", "us/page", "again ms", "exits");
        snprintf(num, sizeof num, "%lu", mb);
        for (size_t i = 0; i < sizeof backings / sizeof backings[0]; i++)
            for (int r = 0; r < 2; r++)
                if ((!only_backing || !strcmp(only_backing, backings[i])) && (!only_run || !strcmp(only_run, runs[r])))
                    spawn("mem", backings[i], runs[r], num, NULL);
    }
    if (par) {
        printf("\nseveral vCPUs write %lu MB of new memory together\n", mb);
        printf("%-6s %5s %9s %12s %14s %9s\n", "call", "vCPUs", "ms", "us/page each", "pages/s in all", "MB/s");
        snprintf(num, sizeof num, "%lu", mb);
        for (int r = 0; r < 2; r++)
            for (int v = 1; v <= 6; v++) {
                char vs[4];
                snprintf(vs, sizeof vs, "%d", v);
                if (v != 5 && (!only_run || !strcmp(only_run, runs[r]))) spawn("par", runs[r], vs, num, NULL);
            }
    }
    if (ex) {
        static const char *const insns[] = {"out", "cpuid"};
        static const char *const reads[] = {"bare", "after", "before"};
        printf("\ncost of one exit (bare = read reason, move RIP; before/after = uvm-vmm's VMCS reads per I/O exit)\n");
        printf("%-14s %-6s %-7s %9s %9s %9s %6s %8s\n", "guest loop", "call", "reads", "loops", "ms", "exits", "other", "us/loop");
        snprintf(num, sizeof num, "%lu", n);
        for (int i = 0; i < 2; i++)
            for (int r = 0; r < 2; r++)
                for (int k = 0; k < 3; k++)
                    if (!only_run || !strcmp(only_run, runs[r])) spawn("exit", insns[i], runs[r], reads[k], num);
        for (int r = 0; r < 2; r++)
            if (!only_run || !strcmp(only_run, runs[r])) spawn("exit", "rdtsc", runs[r], "bare", "5000000");
    }
    if (vmcs) {
        printf("\none VMCS or register access\n");
        spawn("vmcs", NULL, NULL, NULL, NULL);
    }
    if (kick) {
        printf("\nhv_vcpu_interrupt\n");
        for (int r = 0; r < 2; r++) spawn("kick", runs[r], NULL, NULL, NULL);
    }
    fflush(stdout);
    return 0;
}

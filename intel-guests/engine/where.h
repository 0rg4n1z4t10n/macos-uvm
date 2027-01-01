// SPDX-License-Identifier: Apache-2.0
//
// Where a processor's time goes, a part of the engine's translate.c. UVM_VMM_ENGINE_SAMPLES=FILE stops each processor a thousand times a second and writes a line:
// the milliseconds, the processor, and
//   H, the host call that the engine is at work on, outside the VM
//   M, the place in the monitor and what called it
//   S, the place in the stubs, what called it, the guest's block of that, and the guest's address that is looked up
//   C, the place in the code cache, its instruction, the guest's block, and the words since the block's entry
// The Hypervisor framework's hv_vcpu_run is wrapped for that: this file's comes first when the engine is linked.
#ifdef __APPLE__
typedef int hv_return_t;
typedef u64 hv_vcpu_t;
typedef u32 hv_reg_t;
enum { HV_REG_X0 = 0, HV_REG_LR = 30, HV_REG_PC = 31, HV_REG_CPSR = 34 };
extern hv_return_t hv_vcpu_get_reg(hv_vcpu_t, hv_reg_t, u64 *), hv_vcpus_exit(hv_vcpu_t *, u32);
#include <dlfcn.h>
#define RUN hv_vcpu_run
#define RUN_REALLY where_run
static hv_return_t (*where_run)(hv_vcpu_t);
static void where_find(void) { where_run = (hv_return_t(*)(hv_vcpu_t))dlsym(dlopen("/System/Library/Frameworks/Hypervisor.framework/Hypervisor", RTLD_LAZY), "hv_vcpu_run"); }
#else
#include <Hypervisor/Hypervisor.h>
#define RUN __wrap_hv_vcpu_run
#define RUN_REALLY __real_hv_vcpu_run
hv_return_t __real_hv_vcpu_run(hv_vcpu_t);
static void where_find(void) {}
#endif
#include <pthread.h>
#include <unistd.h>

static struct {
    u64 id;
    u32 inside, asked, call;
} where_cpu[64];
static u32 where_cpus;
static FILE *where_file;
static u64 where_from;
static __thread u32 where_mine; // index + 1

static u64 where_ms(void) { return (mach_absolute_time() - where_from) / 24000; }

static void *where_ask(void *unused) {
    (void)unused;
    for (;;) {
        usleep(1000);
        const u32 n = __atomic_load_n(&where_cpus, __ATOMIC_ACQUIRE);
        for (u32 i = 0; i < n; i++) {
            if (__atomic_load_n(&where_cpu[i].inside, __ATOMIC_SEQ_CST)) {
                hv_vcpu_t id = (hv_vcpu_t)where_cpu[i].id;
                __atomic_exchange_n(&where_cpu[i].asked, 1, __ATOMIC_SEQ_CST);
                hv_vcpus_exit(&id, 1);
            } else
                fprintf(where_file, "%llu %u H %u\n", (unsigned long long)where_ms(), i, where_cpu[i].call);
        }
    }
    return NULL;
}

static void where_begin(void) {
    where_find();
    const char *path = getenv("UVM_VMM_ENGINE_SAMPLES");
    pthread_t thread;
    if (!path || !(where_file = fopen(path, "w")))
        return;
    setvbuf(where_file, NULL, _IOFBF, 1 << 20);
    where_from = mach_absolute_time();
    pthread_create(&thread, NULL, where_ask, NULL);
}

static const HostBlock *where_block(u64 word) {
    const int part = word >= CC_PART2_WORD;
    u32 first = BLOCK_BASE(part), lo = first, hi = first + hblock_count[part];
    while (lo < hi) {
        u32 mid = (lo + hi) / 2;
        if (hblock_entry_words[mid] <= word)
            lo = mid + 1;
        else
            hi = mid;
    }
    return lo != first ? &hblocks[lo - 1] : NULL;
}

static void where_note(u32 cpu, hv_vcpu_t id) {
    u64 pc = 0, lr = 0, flags = 0;
    hv_vcpu_get_reg(id, HV_REG_PC, &pc);
    hv_vcpu_get_reg(id, HV_REG_LR, &lr);
    hv_vcpu_get_reg(id, HV_REG_CPSR, &flags);
    char line[320];
    int n = snprintf(line, sizeof line, "%llu %u ", (unsigned long long)where_ms(), cpu);
    const u64 at = pc - PRIV_VA, word = (at - OFF_CC) / 4;
    if (flags & 0xc)
        n += snprintf(line + n, sizeof line - n, "M %llx %llx", (unsigned long long)at, (unsigned long long)(lr - PRIV_VA));
    else if ((at >= OFF_STUBS && at < OFF_STUBS + STUBS_BYTES) || (at >= OFF_STUBS_0B && at < OFF_STUBS_0B + STUBS_BYTES) || (at >= OFF_STUBS2 && at < OFF_STUBS2 + STUBS_BYTES)) {
        const u64 from = lr - PRIV_VA;
        const HostBlock *hb = from >= OFF_CC && from < OFF_CC2 + CC_SIZE ? where_block((from - OFF_CC) / 4) : NULL;
        u64 target = 0;
        hv_vcpu_get_reg(id, HV_REG_X0 + 16, &target);
        n += snprintf(line + n, sizeof line - n, "S %llx %llx %llx %llx", (unsigned long long)(at & (STUBS_BYTES - 1)), (unsigned long long)from, hb ? (unsigned long long)hb->rip : 0, (unsigned long long)target);
    } else if (at >= OFF_CC && at < OFF_CC2 + CC_SIZE) {
        const HostBlock *hb = where_block(word);
        n += snprintf(line + n, sizeof line - n, "C %llx %08x %llx %llu", (unsigned long long)word, cc_base[word], hb ? (unsigned long long)hb->rip : 0, hb ? (unsigned long long)(word - hb->entry_word) : 0);
    } else
        n += snprintf(line + n, sizeof line - n, "? %llx %llx", (unsigned long long)pc, (unsigned long long)flags);
    fprintf(where_file, "%s\n", line);
}

hv_return_t RUN(hv_vcpu_t id) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    if (!where_mine) {
        pthread_once(&once, where_begin);
        u32 i = __atomic_fetch_add(&where_cpus, 1, __ATOMIC_ACQ_REL);
        if (i >= 64)
            abort();
        where_cpu[i].id = id;
        where_mine = i + 1;
    }
    if (!where_file)
        return RUN_REALLY(id);
    const u32 i = where_mine - 1;
    __atomic_store_n(&where_cpu[i].inside, 1, __ATOMIC_SEQ_CST);
    const hv_return_t r = RUN_REALLY(id);
    __atomic_store_n(&where_cpu[i].inside, 0, __ATOMIC_SEQ_CST);
    u64 call = 0;
    hv_vcpu_get_reg(id, HV_REG_X0, &call);
    if (__atomic_exchange_n(&where_cpu[i].asked, 0, __ATOMIC_SEQ_CST))
        where_note(i, id), call = 99;
    where_cpu[i].call = call < 100 ? (u32)call : 98;
    return r;
}

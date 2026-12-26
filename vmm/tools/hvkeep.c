// hvkeep: one VM whose processors are kept and used again, round after round, in one process.
// GitHub's Macs go silent after some 17 VMs with four processors each (docs/silent-macs.md). Do they last
// if the processors aren't made anew? No firmware, disk or guest OS.
// Build: clang -O2 -o hvkeep hvkeep.c -framework Hypervisor
//        codesign -f -s - --entitlements hv.entitlements hvkeep
// Run:   ./hvkeep [-m MILLISECONDS] [-n PAGES] STEP:ROUNDS...
// Steps: one    one processor runs, the other three wait
//        four   four run, on the memory of the round before
//        guest  four run as if for a new guest: first state, new memory
// In a round each processor writes to PAGES pages, one about every 0.1 ms and with an exit after each, then
// spins until the round's time is over. A line for each round says when it ended.
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include "hvguest.h"

#define CPUS 4
#define PAUSES 2500

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static hv_vcpuid_t ids[CPUS];
static unsigned long exits[CPUS], pages_done[CPUS];
static int made, round_now, active, finished;
static volatile int stop;
static uint32_t pages = 3000;

static double now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec * 1000 + (double)t.tv_nsec / 1e6;
}

// mov edi, RAM; mov ecx, PAGES; 1: mov [edi], edi; add edi, 4096; mov edx, PAUSES; 2: pause; dec edx; jnz 2b;
// out 0xe9, al; dec ecx; jnz 1b; 3: pause; jmp 3b
static void guest_code(int cpu) {
    static const uint8_t code[] = {0xbf, 0, 0, 0, 0, 0xb9, 0, 0, 0, 0, 0x89, 0x3f, 0x81, 0xc7, 0x00, 0x10, 0x00, 0x00, 0xba, 0, 0, 0, 0,
                                   0xf3, 0x90, 0x4a, 0x75, 0xfb, 0xe6, 0xe9, 0x49, 0x75, 0xe9, 0xf3, 0x90, 0xeb, 0xfc};
    uint8_t *p = g_code + CODE + 0x100 * cpu;
    memcpy(p, code, sizeof code);
    put32(p + 1, (uint32_t)(RAM_GPA + (uint64_t)cpu * pages * PAGE));
    put32(p + 6, pages);
    put32(p + 19, PAUSES);
}

static void run_round(int cpu) {
    static const hv_x86_reg_t general[] = {HV_X86_RAX, HV_X86_RBX, HV_X86_RCX, HV_X86_RDX, HV_X86_RSI, HV_X86_RDI, HV_X86_RBP};
    vcpu_state();
    for (size_t i = 0; i < sizeof general / sizeof *general; i++) CHECK(hv_vcpu_write_register(g_vcpu, general[i], 0));
    CHECK(hv_vcpu_write_register(g_vcpu, HV_X86_RIP, CODE + 0x100 * (uint64_t)cpu));
    CHECK(hv_vcpu_invalidate_tlb(g_vcpu));
    while (!stop) {
        CHECK(hv_vcpu_run(g_vcpu));
        exits[cpu]++;
        uint64_t rip = 0, reason = rd(VMCS_RO_EXIT_REASON) & 0xffff;
        if (reason == VMX_REASON_EPT_VIOLATION || reason == VMX_REASON_IRQ) continue;
        if (reason != VMX_REASON_IO) {
            printf("processor %d: unexpected exit %llu\n", cpu, (unsigned long long)reason);
            fflush(stdout);
            _exit(1);
        }
        pages_done[cpu]++;
        CHECK(hv_vcpu_read_register(g_vcpu, HV_X86_RIP, &rip));
        CHECK(hv_vcpu_write_register(g_vcpu, HV_X86_RIP, rip + 2));
    }
}

static void *processor(void *arg) {
    int cpu = (int)(intptr_t)arg, seen = 0;
    pthread_mutex_lock(&lock);
    vcpu_make();
    ids[cpu] = g_vcpu;
    made++;
    pthread_cond_broadcast(&changed);
    for (;;) {
        while (round_now == seen) pthread_cond_wait(&changed, &lock);
        seen = round_now;
        if (seen < 0) break;
        if (cpu >= active) continue;
        pthread_mutex_unlock(&lock);
        run_round(cpu);
        pthread_mutex_lock(&lock);
        finished++;
        pthread_cond_broadcast(&changed);
    }
    CHECK(hv_vcpu_destroy(g_vcpu));
    pthread_mutex_unlock(&lock);
    return NULL;
}

static uint8_t *new_memory(uint8_t *old, size_t size) {
    if (old != NULL) {
        CHECK(hv_vm_unmap(RAM_GPA, size));
        munmap(old, size);
    }
    uint8_t *p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (p == MAP_FAILED) { printf("mmap: %s\n", strerror(errno)); _exit(1); }
    CHECK(hv_vm_map(p, RAM_GPA, size, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    return p;
}

int main(int argc, char **argv) {
    static const char *const steps[] = {"one", "four", "guest"};
    pthread_t threads[CPUS];
    int opt, ms = 1000, all = 0;
    while ((opt = getopt(argc, argv, "m:n:")) != -1) {
        if (opt == 'm') ms = atoi(optarg);
        else if (opt == 'n') pages = (uint32_t)atoi(optarg);
        else return 2;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    size_t size = (size_t)CPUS * pages * PAGE;
    vm_setup();
    uint8_t *ram = new_memory(NULL, size);
    for (int i = 0; i < CPUS; i++) guest_code(i);
    for (int i = 0; i < CPUS; i++) pthread_create(&threads[i], NULL, processor, (void *)(intptr_t)i);
    pthread_mutex_lock(&lock);
    while (made < CPUS) pthread_cond_wait(&changed, &lock);
    pthread_mutex_unlock(&lock);
    for (int a = optind; a < argc; a++) {
        char *colon = strchr(argv[a], ':');
        int step = 0, rounds = colon != NULL ? atoi(colon + 1) : 0;
        if (colon != NULL) *colon = 0;
        while (step < 3 && strcmp(steps[step], argv[a])) step++;
        if (step == 3 || rounds < 1) { fprintf(stderr, "no step %s\n", argv[a]); return 2; }
        for (int r = 1; r <= rounds; r++) {
            unsigned long e = 0, w = 0, right = 0;
            char clock[16];
            time_t t = time(NULL);
            if (step == 2) ram = new_memory(ram, size);
            for (int i = 0; i < CPUS; i++) exits[i] = pages_done[i] = 0;
            alarm(60);
            pthread_mutex_lock(&lock);
            stop = finished = 0;
            active = step == 0 ? 1 : CPUS;
            round_now++;
            pthread_cond_broadcast(&changed);
            pthread_mutex_unlock(&lock);
            usleep((useconds_t)ms * 1000);
            double asked = now_ms();
            stop = 1;
            for (int done = 0; !done;) {
                CHECK(hv_vcpu_interrupt(ids, (unsigned)active));
                usleep(500);
                pthread_mutex_lock(&lock);
                done = finished == active;
                pthread_mutex_unlock(&lock);
            }
            for (int i = 0; i < active; i++) { e += exits[i]; w += pages_done[i]; }
            for (uint64_t o = 0; o < size; o += PAGE) right += *(uint32_t *)(ram + o) == RAM_GPA + o;
            strftime(clock, sizeof clock, "%H:%M:%S", gmtime(&t));
            printf("%s round %d: %s %d of %d, %lu pages (%lu right in memory), %lu exits, stopped in %.1f ms\n", clock, ++all, argv[a], r, rounds, w, right, e, now_ms() - asked);
        }
    }
    pthread_mutex_lock(&lock);
    round_now = -1;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
    for (int i = 0; i < CPUS; i++) pthread_join(threads[i], NULL);
    CHECK(hv_vm_destroy());
    printf("%d rounds with the same %d processors\n", all, CPUS);
    return 0;
}

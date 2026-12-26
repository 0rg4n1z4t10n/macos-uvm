// hvstress: repeats one step of a VM's life, each time in a new process, to find
// the step after which GitHub's Macs go silent. No firmware, disk or guest OS.
// Build: clang -O2 -o hvstress hvstress.c -framework Hypervisor
//        codesign -f -s - --entitlements hv.entitlements hvstress
// Run:   ./hvstress [-H] [-w SECONDS] COUNT STAGE...
// Each stage does what the ones before it do, and more. -H keeps another VM with
// one vCPU open in a process of its own meanwhile. -w: pause after a stage, so
// that a log that stops names the right one.
#define main hvbench_main
#include "hvbench.c"
#undef main
#include <time.h>

enum { VM, MAP, VCPU, RUN, TOUCH, KICK, SMP, NSTAGES };
static const char *const stages[NSTAGES] = {"vm", "map", "vcpu", "run", "touch", "kick", "smp"};

#define GUEST_RAM (1024 * MB)
#define TOUCHED (32 * MB)

static pthread_mutex_t setup_lock = PTHREAD_MUTEX_INITIALIZER;
static hv_vcpuid_t ids[4];
static volatile int ready, stop;

static void *spin(void *arg) {
    int i = (int)(intptr_t)arg;
    pthread_mutex_lock(&setup_lock);
    vcpu_setup();
    ids[i] = g_vcpu;
    ready++;
    pthread_mutex_unlock(&setup_lock);
    while (!stop) CHECK(hv_vcpu_run(ids[i]));
    CHECK(hv_vcpu_destroy(ids[i]));
    return NULL;
}

static void smp(void) {
    static const uint8_t loop[] = {0xeb, 0xfe};
    pthread_t t[4];
    memcpy(g_code + CODE, loop, sizeof loop);
    for (int i = 0; i < 4; i++) pthread_create(&t[i], NULL, spin, (void *)(intptr_t)i);
    while (ready < 4) usleep(100);
    for (int k = 0; k < 100; k++) {
        hv_vcpu_interrupt(ids, 4);
        usleep(500);
    }
    stop = 1;
    for (int k = 0; k < 200; k++) {
        hv_vcpu_interrupt(ids, 4);
        usleep(500);
    }
    for (int i = 0; i < 4; i++) pthread_join(t[i], NULL);
}

static void guest_code(const uint8_t *code, size_t n, uint32_t a, uint32_t b) {
    memcpy(g_code + CODE, code, n);
    put32(g_code + CODE + 1, a);
    if (b) put32(g_code + CODE + 6, b);
}

static void once(int stage) {
    static const uint8_t out[] = {0xbe, 0, 0, 0, 0, 0xe6, 0xe9, 0x4e, 0x75, 0xfb, 0xf4};
    static const uint8_t touch_ram[] = {0xbf, 0, 0, 0, 0, 0xb9, 0, 0, 0, 0,
                                        0x89, 0x3f, 0x81, 0xc7, 0x00, 0x10, 0x00, 0x00, 0x49, 0x75, 0xf5, 0xf4};
    vm_setup();
    if (stage >= MAP) CHECK(hv_vm_map(valloc(GUEST_RAM), RAM_GPA, GUEST_RAM, HV_MEMORY_READ | HV_MEMORY_WRITE | HV_MEMORY_EXEC));
    if (stage == SMP) {
        smp();
    } else if (stage >= VCPU) {
        vcpu_setup();
        if (stage >= RUN) { guest_code(out, sizeof out, 2000, 0); drive(run_old, READ_BARE); }
        if (stage >= TOUCH) { guest_code(touch_ram, sizeof touch_ram, RAM_GPA, (uint32_t)(TOUCHED / PAGE)); drive(run_old, READ_BARE); }
        if (stage >= KICK) {
            for (int i = 0; i < 200; i++) {
                hv_vcpu_interrupt(&g_vcpu, 1);
                hv_vcpu_write_register(g_vcpu, HV_X86_RIP, CODE + sizeof touch_ram - 1);
                CHECK(hv_vcpu_run(g_vcpu));
            }
        }
        CHECK(hv_vcpu_destroy(g_vcpu));
    }
    CHECK(hv_vm_destroy());
}

static pid_t hold(void) {
    pid_t pid = fork();
    if (pid == 0) {
        vm_setup();
        vcpu_setup();
        drive(run_old, READ_BARE);
        printf("holding a VM with one vCPU, pid %d\n", getpid());
        for (;;) pause();
    }
    sleep(1);
    return pid;
}

int main(int argc, char **argv) {
    int opt, hold_vm = 0, wait_s = 12;
    pid_t holder = 0;
    while ((opt = getopt(argc, argv, "Hw:")) != -1) {
        if (opt == 'H') hold_vm = 1;
        else if (opt == 'w') wait_s = atoi(optarg);
        else return 2;
    }
    int count = optind < argc ? atoi(argv[optind]) : 0;
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (hold_vm) holder = hold();
    for (int a = optind + 1; a < argc; a++) {
        int stage = 0;
        while (stage < NSTAGES && strcmp(stages[stage], argv[a])) stage++;
        if (stage == NSTAGES) { fprintf(stderr, "no stage %s\n", argv[a]); return 2; }
        double t0 = now_us();
        int failed = 0;
        for (int i = 1; i <= count; i++) {
            int status = 0;
            pid_t pid = fork();
            if (pid == 0) { alarm(20); once(stage); _exit(0); }
            waitpid(pid, &status, 0);
            if (status) failed++;
            if (i == 1 || i == count || i % (count / 10 ? count / 10 : 1) == 0) {
                char now[16];
                time_t t = time(NULL);
                strftime(now, sizeof now, "%H:%M:%S", gmtime(&t));
                printf("%s %-5s %4d of %d, %d failed (last status %#x), %.1f ms each\n", now, stages[stage], i, count,
                       failed, (unsigned)status, (now_us() - t0) / 1000 / i);
            }
        }
        sleep((unsigned)wait_s);
    }
    if (holder > 0) kill(holder, SIGTERM);
    return 0;
}

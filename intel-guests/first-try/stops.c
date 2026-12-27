/* How long a program of ours takes to stop at an instruction that isn't allowed and to go on. Under Rosetta that is the price of each step that a monitor around Rosetta would have to take over.
 * Stops as a signal in the same thread, and as a Mach message that another thread answers. Then: new code at an address of our choice until it has run once. */
#include <mach/mach.h>
#include <mach/thread_status.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <time.h>
#include <unistd.h>

#ifdef __x86_64__
#define PC(state) (state)->__rip
#define STATE x86_THREAD_STATE64
#define STATE_COUNT x86_THREAD_STATE64_COUNT
typedef x86_thread_state64_t registers;
#define REFUSED() __asm__ volatile(".byte 0x0f, 0x0b, 0x90, 0x90" : : : "memory") /* ud2 */
#define READ(p) do { long v; __asm__ volatile(".byte 0x48, 0x8b, 0x01, 0x90" : "=a"(v) : "c"(p) : "memory"); } while (0) /* mov rax, [rcx] */
#else
#define PC(state) (state)->__pc
#define STATE ARM_THREAD_STATE64
#define STATE_COUNT ARM_THREAD_STATE64_COUNT
typedef arm_thread_state64_t registers;
#define REFUSED() __asm__ volatile("udf #0" : : : "memory")
#define READ(p) do { long v; __asm__ volatile("ldr %0, [%1]" : "=r"(v) : "r"(p) : "memory"); } while (0)
#endif

enum { TIMES = 20000 };
static volatile long stops;

static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static void on_signal(int n, siginfo_t *i, void *c) {
    (void)n, (void)i;
    PC(&((ucontext_t *)c)->uc_mcontext->__ss) += 4;
    stops++;
}

extern boolean_t exc_server(mach_msg_header_t *in, mach_msg_header_t *out);
kern_return_t catch_exception_raise_state(mach_port_t port, exception_type_t kind, const exception_data_t code, mach_msg_type_number_t codes, int *flavor, const thread_state_t in, mach_msg_type_number_t in_count,
                                          thread_state_t out, mach_msg_type_number_t *out_count) {
    (void)port, (void)kind, (void)code, (void)codes, (void)flavor;
    memcpy(out, in, in_count * sizeof *in);
    *out_count = in_count;
    PC((registers *)out) += 4;
    stops++;
    return KERN_SUCCESS;
}
kern_return_t catch_exception_raise(mach_port_t a, mach_port_t b, mach_port_t c, exception_type_t d, exception_data_t e, mach_msg_type_number_t f) {
    (void)a, (void)b, (void)c, (void)d, (void)e, (void)f;
    return KERN_FAILURE;
}
kern_return_t catch_exception_raise_state_identity(mach_port_t a, mach_port_t b, mach_port_t c, exception_type_t d, exception_data_t e, mach_msg_type_number_t f, int *g, thread_state_t h, mach_msg_type_number_t i,
                                                   thread_state_t j, mach_msg_type_number_t *k) {
    (void)a, (void)b, (void)c, (void)d, (void)e, (void)f, (void)g, (void)h, (void)i, (void)j, (void)k;
    return KERN_FAILURE;
}

static mach_port_t port;
static void *answer(void *arg) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    mach_msg_server(exc_server, 4096, port, 0);
    return arg;
}

static void time_stops(const char *how) {
    void *nothing = mmap(NULL, 16384, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
    for (int kind = 0; kind < 2; kind++) {
        double best = 0;
        for (int round = 0; round < 3; round++) {
            stops = 0;
            double t = now();
            for (int i = 0; i < TIMES; i++) if (kind) READ(nothing); else REFUSED();
            t = (now() - t) / TIMES;
            if (!round || t < best) best = t;
        }
        printf("STOPS %s, %s = %.0f ns%s\n", how, kind ? "memory that isn't there" : "refused instruction", best, stops == TIMES ? "" : ", but not all were counted");
    }
}

#ifdef __x86_64__
static void new_code(void) {
    enum { PAGES = 2000 };
    unsigned char *want = (unsigned char *)0x200000000000;
    double writable = 0, first = 0, again = 0;
    for (int i = 0; i < PAGES; i++) {
        double a = now();
        unsigned char *p = mmap(want + i * 65536l, 4096, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
        if (p == MAP_FAILED) { perror("STOPS new code: no memory at the address of our choice"); return; }
        for (int k = 0; k < 16; k++) p[k * 7] = 0x48, p[k * 7 + 1] = 0x81, p[k * 7 + 2] = 0xc7, *(int *)(p + k * 7 + 3) = i + k; /* add rdi, number */
        memcpy(p + 112, "\x48\x89\xf8\xc3", 4); /* mov rax, rdi; ret */
        if (mprotect(p, 4096, PROT_READ | PROT_EXEC)) { perror("STOPS new code: it can't be made to run"); return; }
        double b = now();
        long x = ((long (*)(long))p)(i);
        double c = now();
        x += ((long (*)(long))p)(i);
        double d = now();
        if (x != 2 * (i + 16l * i + 120)) { printf("STOPS new code: wrong result\n"); return; }
        writable += b - a, first += c - b, again += d - c;
    }
    printf("STOPS new block of 18 instructions at an address of our choice: making it %.0f ns, first run %.0f ns, second run %.0f ns\n", writable / PAGES, first / PAGES, again / PAGES);
}
#endif

int main(void) {
    struct sigaction a = {.sa_sigaction = on_signal, .sa_flags = SA_SIGINFO};
    setvbuf(stdout, NULL, _IOLBF, 0);
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    alarm(60);
    double t = now();
    for (int i = 0; i < TIMES; i++) getppid();
    printf("STOPS system call = %.0f ns\n", (now() - t) / TIMES);
#ifdef __x86_64__
    new_code();
#endif
    sigaction(SIGILL, &a, NULL), sigaction(SIGSEGV, &a, NULL), sigaction(SIGBUS, &a, NULL);
    time_stops("signal");
    pthread_t thread;
    kern_return_t r = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port);
    if (!r) r = mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND);
    if (!r) r = thread_set_exception_ports(mach_thread_self(), EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BAD_ACCESS, port, EXCEPTION_STATE, STATE);
    if (r) return printf("STOPS message to another thread: %s\n", mach_error_string(r)), 1;
    pthread_create(&thread, NULL, answer, NULL);
    time_stops("message to another thread");
    printf("STOPS end\n");
    return 0;
}

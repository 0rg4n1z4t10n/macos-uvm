/* Runs in the guest: where each thread of some programs stands, to see what a program that does nothing waits for.
 * uvm-where --texts LIBRARY WORD: the texts in a library that hold WORD, each with its neighbours, which mostly belong to the same function.
 * uvm-where --crashes: says where any program of macOS crashes from now on, until it's ended.
 * uvm-where PATTERN...: programs with one of these in their path. uvm-where --run PROGRAM ARGUMENT...: runs it and says where it crashes. Its entitlement comes with the trust cache. */
#include <dlfcn.h>
#include <libproc.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <pthread.h>
#include <spawn.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>
#include <uuid/uuid.h>

#define USER_BITS 0x00007fffffffffffull

typedef struct {
    uint64_t version, unslid, size;
    uuid_t uuid;
    const char *path;
    uint64_t offset;
} library;

static library *all;
static int count;
static uint64_t cache, cache_size, moved; /* moved: how much further back the library cache lies in the program looked at */

static void find_libraries(void) {
    const void *(*range)(size_t *) = dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_range");
    bool (*id)(uuid_t) = dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_uuid");
    int (*each)(const uuid_t, void (^)(const library *)) = dlsym(RTLD_DEFAULT, "dyld_shared_cache_iterate_text");
    size_t size;
    uuid_t uuid;
    if (!range || !id || !each || !id(uuid)) return;
    cache = (uint64_t)range(&size), cache_size = size;
    all = calloc(8192, sizeof *all);
    each(uuid, ^(const library *l) {
        if (count < 8192) all[count] = *l, all[count++].path = strdup(l->path);
    });
}

static void name(pid_t pid, uint64_t pc, char *out, size_t len) {
    Dl_info i;
    const uint64_t there = pc;
    if (pc - (cache + moved) < cache_size) pc -= moved;
    for (int k = 0; k < count; k++) {
        if (pc - cache - all[k].offset >= all[k].size) continue;
        const char *file = strrchr(all[k].path, '/') + 1;
        dlopen(all[k].path, RTLD_LAZY);
        if (dladdr((void *)pc, &i) && i.dli_sname) snprintf(out, len, "%s %s+%#llx", file, i.dli_sname, pc - (uint64_t)i.dli_saddr);
        else snprintf(out, len, "%s+%#llx", file, pc - cache - all[k].offset);
        return;
    }
    pc = there;
    char path[PROC_PIDPATHINFO_MAXSIZE] = "";
    proc_regionfilename(pid, pc, path, sizeof path);
    snprintf(out, len, "%s %#llx", strrchr(path, '/') ? strrchr(path, '/') + 1 : "?", pc);
}

static bool get(task_t t, uint64_t at, uint64_t v[2]) {
    mach_vm_size_t n = 0;
    return !mach_vm_read_overwrite(t, at, 16, (mach_vm_address_t)v, &n) && n == 16;
}

/* The library cache can lie elsewhere in another program. dyld keeps its place at byte 176 of the facts about its images. */
static void look_at(task_t t) {
    struct task_dyld_info d = {0};
    mach_msg_type_number_t n = TASK_DYLD_INFO_COUNT;
    uint64_t v[2];
    moved = 0;
    if (!task_info(t, TASK_DYLD_INFO, (task_info_t)&d, &n) && d.all_image_info_addr && get(t, d.all_image_info_addr + 176, v) && v[0]) moved = v[0] - cache;
}

/* What libraries left as their last words, such as the reason of an abort. */
static void last_words(task_t t) {
    static const char *const from[] = {"/usr/lib/system/libsystem_c.dylib", "/usr/lib/system/libsystem_secinit.dylib", "/usr/lib/system/libsystem_sandbox.dylib", "/usr/lib/system/libxpc.dylib",
                                       "/usr/lib/system/libdispatch.dylib", "/usr/lib/system/libsystem_malloc.dylib", "/usr/lib/libobjc.A.dylib", "/usr/lib/libc++abi.dylib", "/usr/lib/swift/libswiftCore.dylib",
                                       "/usr/lib/system/libdyld.dylib", "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"};
    for (size_t k = 0; k < sizeof from / sizeof *from; k++) {
        if (!dlopen(from[k], RTLD_LAZY)) continue;
        for (uint32_t i = 0; i < _dyld_image_count(); i++) {
            if (strcmp(_dyld_get_image_name(i), from[k])) continue;
            unsigned long size = 0;
            uint64_t v[2];
            const uint8_t *at = NULL;
            for (int s = 0; s < 4 && !at; s++) at = getsectiondata((const void *)_dyld_get_image_header(i), (const char *[]){"__DATA", "__DATA_DIRTY", "__DATA_CONST", "__AUTH"}[s], "__crash_info", &size);
            if (!at || !get(t, (uint64_t)at + moved, v) || !v[1]) continue;
            char text[1024] = "";
            mach_vm_size_t got = 0;
            for (mach_vm_size_t want = sizeof text - 1; want && mach_vm_read_overwrite(t, v[1] & USER_BITS, want, (mach_vm_address_t)text, &got); want /= 2);
            if (got) printf("  %s says: %s\n", strrchr(from[k], '/') + 1, text);
        }
    }
}

static void show_thread(pid_t pid, task_t t, thread_t thread, bool registers) {
    arm_thread_state64_t s;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&s, &size)) return;
    uint64_t raw[34], frame[2], fp, last = 0;
    memcpy(raw, &s, sizeof raw);
    char text[512];
    name(pid, raw[32] & USER_BITS, text, sizeof text);
    printf("    %s\n", text);
    name(pid, raw[30] & USER_BITS, text, sizeof text);
    printf("    %s\n", text);
    fp = raw[29] & USER_BITS;
    for (int depth = 0; depth < 40 && fp > last && get(t, fp, frame); depth++) {
        last = fp, fp = frame[0] & USER_BITS;
        if (!(frame[1] & USER_BITS)) break;
        name(pid, frame[1] & USER_BITS, text, sizeof text);
        printf("    %s\n", text);
    }
    for (int i = 0; registers && i < 29; i++) printf("%sx%d=%#llx", i % 8 ? " " : "\n    ", i, raw[i]);
    if (registers) puts("");
}

static void show(pid_t pid, task_t t) {
    thread_act_array_t threads;
    mach_msg_type_number_t n;
    kern_return_t bad = t ? 0 : task_for_pid(mach_task_self(), pid, &t);
    if (bad || (bad = task_threads(t, &threads, &n))) { printf("  can't be read: %s\n", mach_error_string(bad)); return; }
    look_at(t);
    for (unsigned i = 0; i < n; i++) {
        printf("  thread %u\n", i);
        show_thread(pid, t, threads[i], false);
    }
}

static int texts(const char *path, const char *word) {
    const char *sections[] = {"__cstring", "__oslogstring"}, *near[9] = {0};
    if (!dlopen(path, RTLD_LAZY)) return printf("%s\n", dlerror()), 1;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        if (strcmp(_dyld_get_image_name(i), path)) continue;
        for (int s = 0; s < 2; s++) {
            unsigned long size = 0;
            const char *p = (const char *)getsectiondata((const void *)_dyld_get_image_header(i), "__TEXT", sections[s], &size), *end = p + size;
            int left = 0, n = 0;
            for (; p && p < end; p += strlen(p) + 1, n++) {
                if (strstr(p, word)) {
                    if (!left) for (int k = 8; k > 0; k--) if (n >= k && near[(n - k) % 9]) printf("  %.150s\n", near[(n - k) % 9]);
                    left = 9;
                }
                if (left) printf("%s %.150s\n", strstr(p, word) ? "*" : " ", p), left--;
                near[n % 9] = left ? NULL : p;
            }
        }
    }
    return 0;
}

typedef struct {
    mach_msg_header_t head;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t thread, task;
    NDR_record_t ndr;
    exception_type_t kind;
    mach_msg_type_number_t count;
    int64_t codes[2];
    uint8_t trailer[256];
} crash;

typedef struct { mach_msg_header_t head; NDR_record_t ndr; kern_return_t result; } answer;

static mach_port_t crashes;
static pid_t child;

static void *watch(void *unused) {
    (void)unused;
    for (;;) {
        crash c = {.head = {.msgh_size = sizeof c, .msgh_local_port = crashes}};
        if (mach_msg(&c.head, MACH_RCV_MSG, 0, sizeof c, crashes, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL)) continue;
        pid_t of = child;
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        pid_for_task(c.task.name, &of);
        proc_pidpath(of, path, sizeof path);
        printf("crash: kind %d, codes %#llx %#llx, %d %s\n", c.kind, c.codes[0], c.codes[1], of, path);
        look_at(c.task.name);
        last_words(c.task.name);
        show_thread(of, c.task.name, c.thread.name, true);
        fflush(stdout);
        answer a = {.head = {.msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(c.head.msgh_bits), 0), .msgh_size = sizeof a, .msgh_remote_port = c.head.msgh_remote_port,
                             .msgh_id = c.head.msgh_id + 100}, .ndr = c.ndr, .result = KERN_FAILURE};
        mach_msg(&a.head, MACH_SEND_MSG, sizeof a, 0, MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
    }
}

static int all_crashes(void) {
    host_priv_t host = mach_host_self();
    mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &crashes);
    mach_port_insert_right(mach_task_self(), crashes, crashes, MACH_MSG_TYPE_MAKE_SEND);
    kern_return_t bad = host_set_exception_ports(host, EXC_MASK_CRASH | EXC_MASK_BAD_ACCESS | EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BREAKPOINT | EXC_MASK_GUARD, crashes,
                                                 (exception_behavior_t)(EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES), ARM_THREAD_STATE64);
    if (bad) return printf("macOS doesn't tell about crashes: %s\n", mach_error_string(bad)), 1;
    watch(NULL);
    return 0;
}

/* Where the main thread of the program that --run started stood, every 8 ms for its first seconds, and what the program had read and computed by then. */
#define DEEP 48
typedef struct { double at, cpu; uint64_t chain[DEEP]; int deep, reads; bool waits; } moment;
static moment *moments;
static int seen;
static double begun;
static pthread_mutex_t moments_lock = PTHREAD_MUTEX_INITIALIZER;

static double clock_ms(void) {
    struct timeval t;
    gettimeofday(&t, NULL);
    return (double)t.tv_sec * 1e3 + t.tv_usec / 1e3;
}

static bool take(task_t t, thread_t main, moment *m) {
    arm_thread_state64_t s;
    thread_basic_info_data_t b;
    task_events_info_data_t e;
    task_thread_times_info_data_t c;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT, nb = THREAD_BASIC_INFO_COUNT, ne = TASK_EVENTS_INFO_COUNT, nc = TASK_THREAD_TIMES_INFO_COUNT;
    uint64_t raw[34], frame[2], fp, last = 0;
    m->at = clock_ms(), m->deep = 0;
    if (thread_get_state(main, ARM_THREAD_STATE64, (thread_state_t)&s, &size) || thread_info(main, THREAD_BASIC_INFO, (thread_info_t)&b, &nb)) return false;
    m->waits = b.run_state == TH_STATE_WAITING;
    m->reads = task_info(t, TASK_EVENTS_INFO, (task_info_t)&e, &ne) ? 0 : e.pageins;
    m->cpu = task_info(t, TASK_THREAD_TIMES_INFO, (task_info_t)&c, &nc) ? 0 : (c.user_time.seconds + c.system_time.seconds) * 1e3 + (c.user_time.microseconds + c.system_time.microseconds) / 1e3;
    memcpy(raw, &s, sizeof raw);
    m->chain[m->deep++] = raw[32] & USER_BITS;
    m->chain[m->deep++] = raw[30] & USER_BITS;
    for (fp = raw[29] & USER_BITS; m->deep < DEEP && fp > last && get(t, fp, frame);) {
        last = fp, fp = frame[0] & USER_BITS;
        if (!(frame[1] & USER_BITS)) break;
        m->chain[m->deep++] = frame[1] & USER_BITS;
    }
    return true;
}

static void tell_moments(void) {
    pthread_mutex_lock(&moments_lock);
    FILE *f = seen > 0 ? fopen("/private/tmp/first-seconds", "w") : NULL;
    int n = seen, kept = 0;
    seen = -1;
    if (f) fprintf(f, "%d looks at the main thread; stretches of 24 ms and more where it stood at one place. The time is after the program's start.\n", n);
    for (int i = 0, k; f && i < n; i = k) {
        for (k = i + 1; k < n && moments[k].deep == moments[i].deep && !memcmp(moments[k].chain, moments[i].chain, (size_t)moments[i].deep * 8); k++) {}
        double from = moments[i].at, to = k < n ? moments[k].at : moments[n - 1].at;
        if (to - from < 24 || kept++ == 150) continue;
        fprintf(f, "%6.0f ms, for %4.0f ms, %s, %d reads and %.0f ms of work in the program meanwhile:", from - begun, to - from, moments[i].waits ? "waits" : "runs",
                moments[k < n ? k : n - 1].reads - moments[i].reads, moments[k < n ? k : n - 1].cpu - moments[i].cpu);
        for (int j = 0; j < moments[i].deep; j++) {
            char text[512];
            name(child, moments[i].chain[j], text, sizeof text);
            fprintf(f, "%s %s", j ? " <" : "", text);
        }
        fputs("\n", f);
    }
    /* By quarter seconds: how far the program was. */
    for (int i = 0, next = 0; f && i < n; i++)
        if (moments[i].at - begun >= next || i == n - 1) fprintf(f, "%6.0f ms: %d reads, %.0f ms of work so far\n", moments[i].at - begun, moments[i].reads, moments[i].cpu), next += 250;
    if (f) fclose(f);
    pthread_mutex_unlock(&moments_lock);
}

static void *look_often(void *unused) {
    task_t t;
    thread_act_array_t threads;
    mach_msg_type_number_t n;
    const int most = 1000;
    moments = calloc((size_t)most, sizeof *moments);
    if (!moments || task_for_pid(mach_task_self(), child, &t) || task_threads(t, &threads, &n) || !n) return unused;
    look_at(t);
    while (seen >= 0 && seen < most && clock_ms() - begun < 7000) {
        pthread_mutex_lock(&moments_lock);
        bool good = seen < 0 || take(t, threads[0], &moments[seen]);
        if (seen >= 0) seen += good;
        pthread_mutex_unlock(&moments_lock);
        if (!good) break;
        usleep(7000);
    }
    look_at(t);
    tell_moments();
    return unused;
}

static int run(char **argv) {
    extern char **environ;
    posix_spawnattr_t a;
    pthread_t t;
    int status, bad;
    mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &crashes);
    mach_port_insert_right(mach_task_self(), crashes, crashes, MACH_MSG_TYPE_MAKE_SEND);
    posix_spawnattr_init(&a);
    posix_spawnattr_setexceptionports_np(&a, EXC_MASK_CRASH | EXC_MASK_BAD_ACCESS | EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BREAKPOINT | EXC_MASK_GUARD, crashes,
                                         (exception_behavior_t)(EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES), ARM_THREAD_STATE64);
    /* macOS starts a program for iOS only if it's asked for one: UVM_PLATFORM=2. */
    int (*platform)(posix_spawnattr_t *, int, unsigned) = dlsym(RTLD_DEFAULT, "posix_spawnattr_set_platform_np");
    if (getenv("UVM_PLATFORM") && platform) platform(&a, atoi(getenv("UVM_PLATFORM")), 0);
    pthread_create(&t, NULL, watch, NULL);
    begun = clock_ms();
    if ((bad = posix_spawn(&child, argv[0], NULL, &a, argv, environ))) {
        printf("without a look at crashes: %s\n", strerror(bad));
        if ((bad = posix_spawn(&child, argv[0], NULL, NULL, argv, environ))) return printf("%s: %s\n", argv[0], strerror(bad)), 127;
    }
    fflush(stdout);
    if (getenv("UVM_LOOK")) pthread_create(&t, NULL, look_often, NULL);
    waitpid(child, &status, 0);
    if (moments) tell_moments();
    if (WIFSIGNALED(status)) printf("ended by signal %d\n", WTERMSIG(status));
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

/* Each program and when it started, in seconds after the kernel. */
static int when(void) {
    static pid_t pids[4096];
    struct timeval b;
    size_t size = sizeof b;
    sysctlbyname("kern.boottime", &b, &size, NULL, 0);
    int n = proc_listallpids(pids, sizeof pids);
    for (int i = 0; i < n; i++) {
        struct proc_bsdinfo f;
        struct rusage_info_v2 u = {0};
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &f, sizeof f) != sizeof f) continue;
        proc_pidpath(pids[i], path, sizeof path);
        proc_pid_rusage(pids[i], RUSAGE_INFO_V2, (rusage_info_t *)&u);
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        printf("%8.3f s %5d, %5.0f ms of work, %6llu reads, %6.1f MB read: %s\n", (double)((int64_t)f.pbi_start_tvsec - b.tv_sec) + ((double)f.pbi_start_tvusec - b.tv_usec) / 1e6, pids[i],
               (double)(u.ri_user_time + u.ri_system_time) * tb.numer / tb.denom / 1e6, u.ri_pageins, (double)u.ri_diskio_bytesread / 1e6, *path ? path : f.pbi_name);
    }
    return 0;
}

static double seconds(void) {
    struct timeval t;
    gettimeofday(&t, NULL);
    return (double)t.tv_sec + t.tv_usec / 1e6;
}

#define AGENT "/private/var/run/uvm-agent.sock"
/* 75, once launchd's agent has taken over from the one before: it makes the socket anew. Asking the VM again and again took processor time from launchd. */
static int next_agent(void) {
    struct stat was, is;
    if (stat(AGENT, &was)) return 75;
    for (double end = seconds() + 30; seconds() < end; usleep(500)) if (!stat(AGENT, &is) && is.st_ino != was.st_ino) break;
    return 75;
}

int main(int argc, char **argv) {
    if (argc == 4 && !strcmp(argv[1], "--texts")) return texts(argv[2], argv[3]);
    if (argc > 2 && !strcmp(argv[1], "--run")) return find_libraries(), run(argv + 2);
    if (argc == 2 && !strcmp(argv[1], "--crashes")) return find_libraries(), all_crashes();
    if (argc == 2 && !strcmp(argv[1], "--when")) return when();
    /* "--later PROGRAM...": 75 if this runs under the agent from before launchd, whose programs can't find any service. */
    if (argc > 2 && !strcmp(argv[1], "--later")) {
        mach_port_t any;
        if (bootstrap_look_up(bootstrap_port, "com.apple.system.notification_center", &any) == MACH_SEND_INVALID_DEST) return next_agent();
        execv(argv[2], argv + 2);
        return 127;
    }
    /* "--with SERVICE": waits until a program offers it. 75 as above. */
    if (argc == 3 && !strcmp(argv[1], "--with")) {
        for (double end = seconds() + 30; seconds() < end; usleep(1000)) {
            mach_port_t it;
            kern_return_t bad = bootstrap_look_up(bootstrap_port, argv[2], &it);
            if (!bad || bad == MACH_SEND_INVALID_DEST) return bad ? next_agent() : 0;
        }
        return 1;
    }
    /* "--watch SECONDS PAUSE_MS NAME...": all threads of the programs with these names, again and again, each time after the moment. */
    double until = 0;
    int pause = 0;
    if (argc > 4 && !strcmp(argv[1], "--watch")) until = seconds() + atof(argv[2]), pause = atoi(argv[3]) * 1000, argv += 3, argc -= 3;
    static pid_t pids[4096];
    find_libraries();
    printf("%d libraries, cache at %#llx\n", count, cache);
again:
    if (until) printf("@ %.3f\n", seconds());
    int n = proc_listallpids(pids, sizeof pids);
    for (int i = 0; i < n; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        if (pids[i] == getpid() || proc_pidpath(pids[i], path, sizeof path) <= 0) continue;
        for (int k = 1; k < argc; k++)
            if (strstr(path, argv[k])) { printf("%d %s\n", pids[i], path); show(pids[i], 0); fflush(stdout); break; }
    }
    if (until && seconds() < until) { usleep((useconds_t)pause); goto again; }
    return 0;
}

/* Runs in the guest: where each thread of some programs stands, to see what a program that does nothing waits for.
 * uvm-where PATTERN...: programs with one of these in their path. Its entitlement comes with the trust cache. */
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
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
static uint64_t cache;

static void find_libraries(void) {
    const void *(*range)(size_t *) = dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_range");
    bool (*id)(uuid_t) = dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_uuid");
    int (*each)(const uuid_t, void (^)(const library *)) = dlsym(RTLD_DEFAULT, "dyld_shared_cache_iterate_text");
    size_t size;
    uuid_t uuid;
    if (!range || !id || !each || !id(uuid)) return;
    cache = (uint64_t)range(&size);
    all = calloc(8192, sizeof *all);
    each(uuid, ^(const library *l) {
        if (count < 8192) all[count] = *l, all[count++].path = strdup(l->path);
    });
}

static void name(pid_t pid, uint64_t pc, char *out, size_t len) {
    Dl_info i;
    for (int k = 0; k < count; k++) {
        if (pc - cache - all[k].offset >= all[k].size) continue;
        const char *file = strrchr(all[k].path, '/') + 1;
        dlopen(all[k].path, RTLD_LAZY);
        if (dladdr((void *)pc, &i) && i.dli_sname) snprintf(out, len, "%s %s+%#llx", file, i.dli_sname, pc - (uint64_t)i.dli_saddr);
        else snprintf(out, len, "%s+%#llx", file, pc - cache - all[k].offset);
        return;
    }
    char path[PROC_PIDPATHINFO_MAXSIZE] = "";
    proc_regionfilename(pid, pc, path, sizeof path);
    snprintf(out, len, "%s %#llx", strrchr(path, '/') ? strrchr(path, '/') + 1 : "?", pc);
}

static bool get(task_t t, uint64_t at, uint64_t v[2]) {
    mach_vm_size_t n = 0;
    return !mach_vm_read_overwrite(t, at, 16, (mach_vm_address_t)v, &n) && n == 16;
}

static void show(pid_t pid) {
    task_t t;
    thread_act_array_t threads;
    mach_msg_type_number_t n;
    kern_return_t bad = task_for_pid(mach_task_self(), pid, &t);
    if (bad || (bad = task_threads(t, &threads, &n))) { printf("  can't be read: %s\n", mach_error_string(bad)); return; }
    for (unsigned i = 0; i < n; i++) {
        arm_thread_state64_t s;
        mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
        if (thread_get_state(threads[i], ARM_THREAD_STATE64, (thread_state_t)&s, &size)) continue;
        uint64_t raw[34], frame[2], fp, last = 0;
        memcpy(raw, &s, sizeof raw);
        char text[512];
        printf("  thread %u\n", i);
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
    }
}

int main(int argc, char **argv) {
    pid_t pids[4096];
    find_libraries();
    printf("%d libraries, cache at %#llx\n", count, cache);
    int n = proc_listallpids(pids, sizeof pids);
    for (int i = 0; i < n; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        if (pids[i] == getpid() || proc_pidpath(pids[i], path, sizeof path) <= 0) continue;
        for (int k = 1; k < argc; k++)
            if (strstr(path, argv[k])) { printf("%d %s\n", pids[i], path); show(pids[i]); fflush(stdout); break; }
    }
    return 0;
}

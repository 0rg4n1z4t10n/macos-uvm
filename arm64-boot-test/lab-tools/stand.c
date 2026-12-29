// uvm-stand PROGRAM MSEC STEP_US [all]: waits in the guest for a program whose path ends so, then notes where its first thread stands every STEP_US (all: every thread that runs), and
// prints it afterwards, one stack a line, with a list of all programs and when they started. Needs guest/where-entitlements.plist. stand-*.pl read what it prints.
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <mach-o/dyld_images.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <uuid/uuid.h>
#define BITS 0x00007fffffffffffull
typedef struct { uint64_t version, unslid, size; uuid_t uuid; const char *path; uint64_t offset; } library;
static library *all; static int count; static uint64_t cache, cache_size, moved;
typedef struct { unsigned us; unsigned short cpu, depth; uint64_t pc[64]; } sample;
static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000; }
static bool get(task_t t, uint64_t at, uint64_t v[2]) { mach_vm_size_t n = 0; return !mach_vm_read_overwrite(t, at, 16, (mach_vm_address_t)v, &n) && n == 16; }
static const char *name(uint64_t pc) {
    static char out[300]; Dl_info i;
    if (pc - (cache + moved) < cache_size) pc -= moved;
    for (int k = 0; k < count; k++) {
        if (pc - cache - all[k].offset >= all[k].size) continue;
        const char *file = strrchr(all[k].path, '/') + 1;
        static char done[8192];
        if (!done[k]) done[k] = 1, dlopen(all[k].path, RTLD_LAZY);
        if (dladdr((void *)pc, &i) && i.dli_sname) snprintf(out, sizeof out, "%s`%.120s", file, i.dli_sname); else snprintf(out, sizeof out, "%s+%#llx", file, pc - cache - all[k].offset);
        return out;
    }
    snprintf(out, sizeof out, "own %#llx", pc); return out;
}
int main(int argc, char **argv) {
    if (argc < 4) return 2;
    const void *(*range)(size_t *) = dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_range"); bool (*id)(uuid_t) = dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_uuid");
    int (*each)(const uuid_t, void (^)(const library *)) = dlsym(RTLD_DEFAULT, "dyld_shared_cache_iterate_text");
    size_t size; uuid_t uuid; id(uuid); cache = (uint64_t)range(&size), cache_size = size; all = calloc(8192, sizeof *all);
    each(uuid, ^(const library *l) { if (count < 8192) all[count] = *l, all[count++].path = strdup(l->path); });
    static pid_t pids[4096]; pid_t pid = 0; size_t len = strlen(argv[1]);
    while (!pid) {
        int n = proc_listallpids(pids, sizeof pids);
        for (int i = 0; i < n && !pid; i++) { char p[PROC_PIDPATHINFO_MAXSIZE] = ""; int l = proc_pidpath(pids[i], p, sizeof p); if (l > (int)len && !strcmp(p + l - len, argv[1]) && p[l - len - 1] == '/') pid = pids[i]; }
        if (!pid) usleep(500);
    }
    uint64_t start = now(), len_us = strtoull(argv[2], 0, 0) * 1000; unsigned step = atoi(argv[3]); int max = (int)(len_us / step) + 10, got = 0;
    task_t t; kern_return_t bad = task_for_pid(mach_task_self(), pid, &t); if (bad) return printf("can't be read: %s\n", mach_error_string(bad)), 1;
    bool every = argc > 4; if (every) max = max * 12;
    sample *s = calloc(max, sizeof *s); thread_t main_thread = 0; struct task_dyld_info d = {0};
    while (now() - start < len_us && got < max - 64) {
        static thread_act_array_t th; static mach_msg_type_number_t tn;
        if (!main_thread || every) { if (th) { for (unsigned i = 0; i < tn; i++) if (every) mach_port_deallocate(mach_task_self(), th[i]); vm_deallocate(mach_task_self(), (vm_address_t)th, tn * sizeof *th); th = NULL; } if (!task_threads(t, &th, &tn) && tn) main_thread = th[0]; else tn = 0; }
        for (unsigned i = 0; i < (every ? tn : tn ? 1 : 0); i++) {
            arm_thread_state64_t st; mach_msg_type_number_t sz = ARM_THREAD_STATE64_COUNT; struct thread_basic_info b; mach_msg_type_number_t bn = THREAD_BASIC_INFO_COUNT;
            thread_info(th[i], THREAD_BASIC_INFO, (thread_info_t)&b, &bn);
            if (every && i && b.run_state != TH_STATE_RUNNING && b.run_state != TH_STATE_UNINTERRUPTIBLE) continue;
            if (thread_get_state(th[i], ARM_THREAD_STATE64, (thread_state_t)&st, &sz)) { main_thread = 0; continue; }
            uint64_t raw[34], frame[2], fp, last = 0; memcpy(raw, &st, sizeof raw); sample *o = s + got++; o->us = (unsigned)(now() - start); o->cpu = (b.run_state == TH_STATE_RUNNING) | i << 1;
            o->pc[o->depth++] = raw[32] & BITS; o->pc[o->depth++] = raw[30] & BITS; fp = raw[29] & BITS;
            while (o->depth < 64 && fp > last && get(t, fp, frame) && (frame[1] & BITS)) last = fp, fp = frame[0] & BITS, o->pc[o->depth++] = frame[1] & BITS;
        }
        usleep(step);
    }
    mach_msg_type_number_t n = TASK_DYLD_INFO_COUNT; uint64_t v[2];
    if (!task_info(t, TASK_DYLD_INFO, (task_info_t)&d, &n) && d.all_image_info_addr && get(t, d.all_image_info_addr + 176, v) && v[0]) moved = v[0] - cache;
    for (int i = 0; i < got; i++) { printf("%u %s", s[i].us / 1000, s[i].cpu & 1 ? "R" : "w"); if (every) printf("%d", s[i].cpu >> 1); for (int k = 0; k < s[i].depth; k++) printf("|%s", name(s[i].pc[k])); puts(""); }
    struct proc_bsdinfo me; proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &me, sizeof me); int all_n = proc_listallpids(pids, sizeof pids);
    for (int i = 0; i < all_n; i++) { struct proc_bsdinfo b; char p[PROC_PIDPATHINFO_MAXSIZE] = ""; if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &b, sizeof b) != sizeof b || proc_pidpath(pids[i], p, sizeof p) <= 0) continue;
        struct proc_taskinfo ti = {0}; proc_pidinfo(pids[i], PROC_PIDTASKINFO, 0, &ti, sizeof ti); printf("P %lld %u %s\n", ((long long)b.pbi_start_tvsec - (long long)me.pbi_start_tvsec) * 1000 + ((long long)b.pbi_start_tvusec - (long long)me.pbi_start_tvusec) / 1000, b.pbi_uid, p); }
    return 0;
}

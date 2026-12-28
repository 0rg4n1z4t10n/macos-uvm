#pragma once
/* UVM_INSIDE="FILE START_MS SECONDS PAUSE_MS": where all threads of this program stand, again and again. For experiments. */
#include <dlfcn.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/time.h>
#include <unistd.h>

static double inside_now(void) { struct timeval t; gettimeofday(&t, NULL); return t.tv_sec + t.tv_usec / 1e6; }

static void *inside_thread(void *arg) {
    char file[1024];
    int start, seconds, pause;
    if (sscanf(arg, "%1023s %d %d %d", file, &start, &seconds, &pause) != 4) return NULL;
    usleep((useconds_t)start * 1000);
    FILE *f = fopen(file, "w");
    if (!f) return NULL;
    for (double end = inside_now() + seconds; inside_now() < end; usleep((useconds_t)pause * 1000)) {
        thread_act_array_t all;
        mach_msg_type_number_t count;
        if (task_threads(mach_task_self(), &all, &count)) break;
        fprintf(f, "@ %.3f\n%d /uvm-start\n", inside_now(), getpid());
        for (unsigned i = 0; i < count; i++) {
            void *at[40];
            int n = 0;
            arm_thread_state64_t s;
            mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
            if (all[i] == mach_thread_self()) continue;
            if (thread_suspend(all[i])) continue;
            if (!thread_get_state(all[i], ARM_THREAD_STATE64, (thread_state_t)&s, &size)) {
                at[n++] = (void *)(__darwin_arm_thread_state64_get_pc(s) & 0x7fffffffffff);
                uintptr_t fp = __darwin_arm_thread_state64_get_fp(s) & 0x7fffffffffff;
                while (n < 40 && fp > 0x1000 && !(fp & 7)) {
                    uintptr_t two[2];
                    vm_size_t got;
                    if (vm_read_overwrite(mach_task_self(), fp, 16, (vm_address_t)two, &got) || got != 16) break;
                    at[n++] = (void *)((two[1] & 0x7fffffffffff) - 4);
                    if ((two[0] & 0x7fffffffffff) <= fp) break;
                    fp = two[0] & 0x7fffffffffff;
                }
            }
            thread_resume(all[i]);
            fprintf(f, "  thread %u\n", i);
            for (int k = 0; k < n; k++) {
                Dl_info d;
                if (dladdr(at[k], &d) && d.dli_fname) {
                    const char *name = strrchr(d.dli_fname, '/');
                    fprintf(f, "    %s %s+0x%lx\n", name ? name + 1 : d.dli_fname, d.dli_sname ?: "?", (uintptr_t)at[k] - (uintptr_t)(d.dli_sname ? d.dli_saddr : d.dli_fbase));
                } else fprintf(f, "    ? %p\n", at[k]);
            }
        }
        vm_deallocate(mach_task_self(), (vm_address_t)all, count * sizeof *all);
    }
    fclose(f);
    return NULL;
}

static inline void inside_start(void) {
    pthread_t t;
    if (getenv("UVM_INSIDE")) pthread_create(&t, NULL, inside_thread, getenv("UVM_INSIDE"));
}

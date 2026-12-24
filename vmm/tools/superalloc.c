// superalloc: take 2 MB pages from the host in steps and say how long each step
// took and what was left, to find where the host stops coping.
// Build: clang -O2 -o superalloc superalloc.c
// Run:   ./superalloc TOTAL_MB [STEP_MB]
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static double now_ms(void) {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e6;
}

static unsigned long pages_mb(unsigned long pages) { return pages * (vm_page_size / 1024) / 1024; }

int main(int argc, char **argv) {
    unsigned long total = argc > 1 ? strtoul(argv[1], NULL, 10) : 64, step = argc > 2 ? strtoul(argv[2], NULL, 10) : 64;
    if (step < 2 || step % 2 || total < step) { fprintf(stderr, "usage: superalloc TOTAL_MB [STEP_MB, even]\n"); return 2; }
    double worst = 0;
    for (unsigned long got = 0; got + step <= total; got += step) {
        double t0 = now_ms();
        for (unsigned long mb = 0; mb < step; mb += 2) {
            mach_vm_address_t a = 0;
            double t = now_ms();
            kern_return_t kr = mach_vm_allocate(mach_task_self(), &a, 2 << 20, VM_FLAGS_ANYWHERE | VM_FLAGS_SUPERPAGE_SIZE_2MB);
            if (kr) { printf("refused after %lu MB: %s\n", got + mb, mach_error_string(kr)); return 1; }
            t = now_ms() - t;
            if (t > worst) worst = t;
        }
        vm_statistics64_data_t v;
        mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
        host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&v, &n);
        printf("%5lu MB: %8.1f ms, slowest page so far %7.1f ms; free %lu MB, wired %lu MB\n", got + step, now_ms() - t0,
               worst, pages_mb(v.free_count), pages_mb(v.wire_count));
        fflush(stdout);
    }
    return 0;
}

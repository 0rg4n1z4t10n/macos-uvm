#pragma once
#include "loader.h"
#include <Hypervisor/Hypervisor.h>
#include <stdbool.h>

#define HV_OK(expr) do { \
    hv_return_t r_ = (expr); \
    if (r_ != HV_SUCCESS) { \
        fprintf(stderr, "error: %s returned %#x (%s:%d)\n", #expr, (unsigned)r_, __FILE__, __LINE__); \
        exit(3); \
    } \
} while (0)

typedef struct {
    bool quiet;
    bool shared_keys;
    int sample_us;
    int seconds;
    int after_user_ms;
    bool kernel_mapped;
    const char *vsock_dir; /* wait for the agent in the guest and run COMMAND */
    const char *command;
} vm_options;

double now_ms(void);
uint64_t guest_clock_rate(void);
void save_guest_clock_rate(uint64_t hz);
extern double process_start_ms;

void vm_defaults(machine *m, uint64_t mem_mb, int cpus);
void vm_pci(machine *m);
void vm_create(const machine *m, void *ram);
int vm_boot(const machine *m, uint8_t *ram, const boot_layout *l, const vm_options *o);
int probe_run(void);

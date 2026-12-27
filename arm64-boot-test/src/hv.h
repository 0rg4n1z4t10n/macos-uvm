#pragma once
#include "loader.h"
#include <Hypervisor/Hypervisor.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

#define HV_OK(expr) do { \
    hv_return_t r_ = (expr); \
    if (r_ != HV_SUCCESS) { \
        fprintf(stderr, "error: %s returned %#x (%s:%d)\n", #expr, (unsigned)r_, __FILE__, __LINE__); \
        exit(VM_FAILED); \
    } \
} while (0)

/* How a VM ended, as the uvm tool knows it. */
enum { VM_POWERED_OFF = 0, VM_BAD_ARGUMENTS = 2, VM_RESTARTED = 10, VM_CRASHED = 11, VM_FAILED = 12, VM_NOT_RUN = 13, VM_FORCED_OFF = 14 };

typedef struct {
    const char *stage, *json;
    int wait_ms;
    bool again;       /* until its status is 0, for as long as wait_ms */
    const char *save; /* the file for what it prints */
} vm_command;

typedef struct {
    bool quiet;
    bool shared_keys;
    bool all_key_calls;
    int ahead_mb; /* so much memory is taken over from the Mac beside the start */
    int sample_us;
    int seconds;
    int after_user_ms;
    bool kernel_mapped;
    const char *vsock_dir; 
    const vm_command *commands; /* run through the agent in the guest, then the VM ends */
    int ncommands;
    FILE *serial; /* run until the guest ends and write its console here, in place of measuring a start */
    int (*add_devices)(void);
    bool graphics, plain; /* the graphics card, or the screen without one of ../pci/screen.h */
    int width, height, per_inch; /* of its display, 0 for none */
    const char *picture;
    void (*frame)(void *surface); /* each new picture of the display, an IOSurface */
    void (*pointer)(void *image, int hot_x, int hot_y); /* the guest's pointer, as gfx_config has it */
} vm_options;

double now_ms(void);
uint64_t guest_clock_rate(void);
void save_guest_clock_rate(uint64_t hz);
extern double process_start_ms;

void vm_defaults(machine *m, uint64_t mem_mb, int cpus);
void vm_pci(machine *m);
/* An access to the PCI bus: its configuration space, message frame and memory. */
bool vm_bus(uint64_t pa, unsigned size, bool write, uint64_t *value);
void vm_create(const machine *m, void *ram);
/* Ends a VM from another thread. */
void vm_stop(int how, const char *why);
/* With `serial` it returns how the VM ended, else 0 when the start got as far as it should. */
int vm_boot(const machine *m, uint8_t *ram, const boot_layout *l, const vm_options *o);
int probe_run(void);

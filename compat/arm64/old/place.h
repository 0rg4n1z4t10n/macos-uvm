#pragma once
#include "../src/dt.h"
#include "../src/loader.h"

/* The device tree of a machine with the A12Z's processor, interrupt controller and serial port and nothing else of it. */
dt_node *old_tree(int cpus);
/* Whether the tree has the PCI host of port.h. */
extern bool old_port;
extern int old_clocks, old_clock_waits, old_moved_register;
/* As boot_place, for a kernel for the A12Z joined with its drivers. READONLY gets the memory that the kernel locks. */
int old_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out, uint64_t readonly[2]);

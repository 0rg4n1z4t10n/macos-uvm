#pragma once
#include "../src/dt.h"
#include "../src/loader.h"

/* The device tree of a machine with the A12Z's processor, interrupt controller and serial port and nothing else of it. */
dt_node *old_tree(int cpus);
/* Whether the tree has the PCI host of port.h. */
extern bool old_port, old_card;
extern int old_clocks, old_clock_waits, old_time, old_built_in, old_no_store, old_no_cipher, old_moved_register, old_no_switch, old_switch_answered, old_idle_left_out, old_packs_itself, old_swaps_taken; /* of the last five each is above 0 when the change was made */
/* Registers, as CHIP_REG names them, that keep 64 bits inside the VM on this Mac, or 0: for the rights of pages and for the switch of runnable memory. */
extern bool old_quiet; /* the kernel gets no serial port that it knows */
enum { OLD_SPARES = 6 };
extern uint32_t old_spares[OLD_SPARES], old_answer;
/* Where the kernel's own exception vectors were found in its code. */
extern uint64_t old_vectors;
/* For Apple's kernels for VMs of macOS 11, as they lie in memory: programs get the A12Z's switch of runnable memory, kept in the register KEPT. 0 if it can't be done. */
int vm_answer_switch(uint8_t *k, size_t klen, uint32_t kept);
int no_idle_pictures(uint8_t *k, size_t klen);
int older_swaps(uint8_t *k, size_t klen);
int wrong_signature_ends_program(uint8_t *k, size_t klen);
/* As boot_place, for a kernel for the A12Z joined with its drivers. READONLY gets the memory that the kernel locks. */
int old_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out, uint64_t readonly[2]);
/* The machine with the A12Z's devices, for a kernel of macOS 11 that knows no other, in place of the one that Apple's framework makes. */
extern bool old_machine;
/* Whether the kernel in FILE is one for the A12Z. */
bool old_kernel(const char *file);
/* As boot_place; the memory that the kernel locks is then in old_readonly. */
int old_boot_place(const machine *m, const boot_inputs *in, uint8_t *ram, boot_layout *out);
extern uint64_t old_readonly[2];

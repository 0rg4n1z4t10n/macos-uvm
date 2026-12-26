#pragma once
/*
 * One CPU for the instruction emulator, and the same instruction run by the
 * real one. Both work on the same addresses: a page of device memory and two
 * of RAM next to it.
 */
#include "../linux/include/compat.h"
#include <stdbool.h>
#include <stdint.h>
#include <xhyve/vmm/vmm.h>
#include <xhyve/vmm/vmm_instruction_emul.h>

enum { RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI };

#define INSN_MMIO 4096
#define INSN_RAM 8192

struct insn_cpu {
	uint64_t r[16], rflags, pad;
	uint8_t fx[512];
	uint8_t mmio[INSN_MMIO], ram[INSN_RAM];
};

extern uint8_t insn_hole[], insn_mmio[], insn_ram[];

void insn_native(struct insn_cpu *c, const uint8_t *insn, int len);

/*
 * How the emulator's CPU is set up beyond the above. 'pt' is what the guest's
 * page tables are read from.
 */
struct insn_env {
	struct vm_guest_paging paging;
	uint64_t cr0;
	struct seg_desc seg;
	uint8_t *pt;
	size_t pt_size;
	int faults;
};

/* False if the emulator can't do it. 'known' is the length the CPU gave, or 15. */
bool insn_emulate(struct insn_cpu *c, struct insn_env *env, const uint8_t *insn, int known, uint64_t gla, uint64_t gpa,
    bool *again);

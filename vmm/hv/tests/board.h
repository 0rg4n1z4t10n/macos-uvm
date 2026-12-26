#pragma once
/*
 * The VMM's user-space half without a CPU: port and memory accesses go
 * through inout.c and mem.c to the devices, as after a VM exit.
 */
#include "../linux/include/compat.h"
#include <stdbool.h>
#include <stdint.h>
#include <xhyve/vmm/vmm_common.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/inout.h>
#include <xhyve/mem.h>
#include <xhyve/pci_emul.h>

#define LOWMEM 0x80000000u

/* 'slots' are what follows -s on the command line. */
void board_init(const char *const *slots);

/* False if the VMM would have ended. */
bool board_io(bool in, int port, int bytes, uint32_t *v);
uint32_t in(int port, int bytes);
void out(int port, int bytes, uint32_t v);
uint64_t mem_get(uint64_t gpa, int size);
void mem_put(uint64_t gpa, int size, uint64_t v);
uint32_t cfg_get(int slot, int reg, int bytes);
void cfg_put(int slot, int reg, int bytes, uint32_t v);

/* What the devices did to the VM. */
extern struct board {
	int resets, poweroffs, msis;
	uint64_t msi_addr, msi_data;
	int isa[16], ioapic[64];
} board;

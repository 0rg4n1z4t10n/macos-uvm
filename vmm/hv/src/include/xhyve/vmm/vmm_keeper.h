#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <mach/mach.h>

/*
 * uvm-mem (keeper/uvm-mem.c) holds 2 MB pages of the host for the VMs to come, zeroed. A request for some is a message without a body;
 * the answer carries a memory entry for each, at most KEEPER_MOST, or no body when all are taken. Two processes that answer each other cost
 * some 0.2 ms on a Mac that is a VM itself, so not one by one. The blocks come back when the process that asked is gone.
 */
#define KEEPER_NAME "macos-uvm.memory"
#define KEEPER_ASK 0x75766d
#define KEEPER_MOST 32
#define KEEPER_BLOCK ((mach_vm_size_t)2 << 20)

struct keeper_answer {
	mach_msg_header_t header;
	mach_msg_body_t body;
	mach_msg_port_descriptor_t block[KEEPER_MOST];
};
#define KEEPER_ANSWER(n) ((mach_msg_size_t)(offsetof(struct keeper_answer, block) + (n) * sizeof(mach_msg_port_descriptor_t)))

/* Whether the next one is there. */
bool vmm_keeper_there(void);
/* One block, or MACH_PORT_NULL for good when there is no keeper or it has none left. */
mach_port_t vmm_keeper_block(void);

#pragma once

#include <mach/mach.h>

/*
 * uvm-mem (keeper/uvm-mem.c) holds 2 MB pages of the host for the VMs to come, zeroed. A request for one is a message without a body;
 * the answer carries a memory entry of 2 MB, or no descriptor when all are taken. A block comes back when the process that asked is gone.
 */
#define KEEPER_NAME "macos-uvm.memory"
#define KEEPER_ASK 0x75766d
#define KEEPER_BLOCK ((mach_vm_size_t)2 << 20)

struct keeper_answer {
	mach_msg_header_t header;
	mach_msg_body_t body;
	mach_msg_port_descriptor_t block;
};

/* One block, or MACH_PORT_NULL for good when there is no keeper or it has none left. */
mach_port_t vmm_keeper_block(void);

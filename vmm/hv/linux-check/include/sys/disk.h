/* The disk ioctls uvm-vmm uses, for the Linux compile check. */
#pragma once

#include <stdint.h>
#include <sys/ioctl.h>

#define DKIOCSYNCHRONIZECACHE _IO('d', 22)
#define DKIOCGETBLOCKSIZE _IOR('d', 24, uint32_t)
#define DKIOCGETBLOCKCOUNT _IOR('d', 25, uint64_t)

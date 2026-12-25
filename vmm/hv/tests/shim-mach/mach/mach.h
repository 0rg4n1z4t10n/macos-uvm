#pragma once
#include <mach/mach_vm.h>
#ifndef KERN_SUCCESS
#define KERN_SUCCESS 0
#endif
#define KERN_FAILURE 5
#define mach_task_self() 0
typedef unsigned mach_msg_size_t;
typedef struct { unsigned msgh_bits; mach_msg_size_t msgh_size; mach_port_t msgh_remote_port, msgh_local_port, msgh_voucher_port; int msgh_id; } mach_msg_header_t;
typedef struct { mach_msg_size_t msgh_descriptor_count; } mach_msg_body_t;
typedef struct { mach_port_t name; mach_msg_size_t pad; unsigned pad2 : 16, disposition : 8, type : 8; } mach_msg_port_descriptor_t;
typedef struct { unsigned type; mach_msg_size_t size; } mach_msg_trailer_t;
#define MACH_MSGH_BITS_COMPLEX 0x80000000u
#define MACH_MSGH_BITS(remote, local) ((remote) | (local) << 8)
#define MACH_MSG_TYPE_COPY_SEND 19
#define MACH_MSG_TYPE_MAKE_SEND_ONCE 21
#define MACH_MSG_PORT_DESCRIPTOR 0
#define MACH_SEND_MSG 1
#define MACH_RCV_MSG 2
#define MACH_SEND_TIMEOUT 0x10
#define MACH_RCV_TIMEOUT 0x100
#define MACH_RCV_TIMED_OUT 0x10004003
#define MACH_PORT_RIGHT_RECEIVE 1
int mach_port_allocate(int task, int right, mach_port_t *name);
int mach_port_deallocate(int task, mach_port_t name);
kern_return_t mach_msg(mach_msg_header_t *m, int option, mach_msg_size_t send, mach_msg_size_t receive, mach_port_t from, unsigned timeout, mach_port_t notify);

#pragma once
#include <mach/mach_vm.h>
#define KERN_FAILURE 5
#define mach_task_self() 0
typedef struct { int unused; } mach_msg_header_t, mach_msg_body_t, mach_msg_port_descriptor_t;
int mach_port_deallocate(int task, mach_port_t name);

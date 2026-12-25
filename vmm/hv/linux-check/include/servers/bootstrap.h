#pragma once
#include <mach/mach.h>
extern mach_port_t bootstrap_port;
kern_return_t bootstrap_check_in(mach_port_t bp, const char *name, mach_port_t *service);
kern_return_t bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *service);
kern_return_t bootstrap_register(mach_port_t bp, const char *name, mach_port_t service);
const char *bootstrap_strerror(kern_return_t r);

#pragma once
#include <mach/mach.h>

extern kern_return_t bootstrap_look_up(mach_port_t where, const char *name, mach_port_t *port);
extern kern_return_t bootstrap_check_in(mach_port_t where, const char *name, mach_port_t *port);

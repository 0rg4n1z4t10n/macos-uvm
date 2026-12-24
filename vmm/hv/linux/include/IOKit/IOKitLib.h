#pragma once
/* A host without an SMC. */
#include <stddef.h>
#include <stdint.h>
typedef int io_service_t, io_connect_t;
#define KERN_SUCCESS 0
#define kIOMainPortDefault 0
#define mach_task_self() 0
#define IOServiceMatching(n) 0
#define IOServiceGetMatchingService(p, d) 0
#define IOServiceOpen(s, t, n, c) (*(c) = 0, 1)
#define IOServiceClose(c) ((void)(c))
#define IOObjectRelease(s) ((void)(s))
#define IOConnectCallStructMethod(c, sel, in, in_size, out, out_size) 1

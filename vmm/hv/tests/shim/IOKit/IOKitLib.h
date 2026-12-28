#pragma once
/* A host whose SMC gives every key as 32 bytes of 'k'. */
#include <stddef.h>
#include <stdint.h>
#include <string.h>
typedef int io_service_t, io_connect_t, io_iterator_t;
#define KERN_SUCCESS 0
#define kIOMainPortDefault 0
#define mach_task_self() 0
#define IOServiceMatching(n) 0
#define IOServiceGetMatchingServices(p, d, i) (*(i) = 2, KERN_SUCCESS)
#define IOIteratorNext(i) ((i)-- > 0) /* two services */
#define IOServiceOpen(s, t, n, c) (*(c) = 1, KERN_SUCCESS)
#define IOServiceClose(c) ((void)(c))
#define IOObjectRelease(s) ((void)(s))
static inline int
IOConnectCallStructMethod(io_connect_t c, uint32_t sel, const void *in,
    size_t in_size, void *out, size_t *out_size)
{
	(void)c, (void)sel, (void)in, (void)in_size;
	memset((char *)out + *out_size - 32, 'k', 32);
	return (KERN_SUCCESS);
}

#pragma once
/* What net_vmnet.c and pci_virtio_net.c use of libdispatch. */
#include <semaphore.h>
#include <stdlib.h>
typedef sem_t *dispatch_semaphore_t;
typedef const char *dispatch_queue_t;
#define DISPATCH_QUEUE_SERIAL 0
#define DISPATCH_TIME_FOREVER 0
#define DISPATCH_TIME_NOW 0
#ifndef NSEC_PER_SEC
#define NSEC_PER_SEC 1000000000ull
#endif
#define dispatch_time(from, ns) ((void)(ns), (from))
#define dispatch_queue_create(name, attr) (name)
#define dispatch_get_global_queue(priority, flags) ("global")
#define dispatch_release(o) ((void)(o))
static inline dispatch_semaphore_t
dispatch_semaphore_create(long n)
{
	dispatch_semaphore_t s = malloc(sizeof(*s));

	sem_init(s, 0, (unsigned)n);
	return (s);
}
#define dispatch_semaphore_signal(s) sem_post(s)
#define dispatch_semaphore_wait(s, t) sem_wait(s)
void dispatch_async(dispatch_queue_t q, void (^block)(void));

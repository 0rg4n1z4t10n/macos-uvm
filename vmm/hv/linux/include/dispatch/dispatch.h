#pragma once
/* What hyperkit.c uses of libdispatch: one-shot and periodic timers, and
 * signals; each block runs on a thread of its own, those of a serial queue one at a time (linux/compat.c). */
#include <signal.h>
#include <stdint.h>

#ifndef NSEC_PER_SEC
#define NSEC_PER_SEC 1000000000ull
#endif
#define DISPATCH_TIME_NOW 0
#define DISPATCH_SOURCE_TYPE_SIGNAL 1
#define DISPATCH_SOURCE_TYPE_TIMER 2

#ifdef __aarch64__	/* the engine brings the real ones, for itself */
#define dispatch_queue_create uvm_dispatch_queue_create
#define dispatch_after uvm_dispatch_after
#define dispatch_source_create uvm_dispatch_source_create
#define dispatch_source_set_event_handler uvm_dispatch_source_set_event_handler
#define dispatch_source_set_timer uvm_dispatch_source_set_timer
#define dispatch_resume uvm_dispatch_resume
#endif

typedef uint64_t dispatch_time_t;
typedef struct dispatch_queue *dispatch_queue_t;
typedef void (^dispatch_block_t)(void);
typedef struct dispatch_source *dispatch_source_t;

#define dispatch_get_global_queue(a, b) ((dispatch_queue_t)0)
#define DISPATCH_QUEUE_SERIAL 0
dispatch_queue_t dispatch_queue_create(const char *name, int kind);
#define dispatch_time(when, ns) ((dispatch_time_t)(ns))
void dispatch_after(dispatch_time_t ns, dispatch_queue_t q, dispatch_block_t block);
dispatch_source_t dispatch_source_create(int type, uintptr_t handle, unsigned long mask, dispatch_queue_t q);
void dispatch_source_set_event_handler(dispatch_source_t s, dispatch_block_t block);
void dispatch_source_set_timer(dispatch_source_t s, dispatch_time_t start, uint64_t every, uint64_t leeway);
void dispatch_resume(dispatch_source_t s);

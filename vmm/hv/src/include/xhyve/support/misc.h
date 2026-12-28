#pragma once

#include <assert.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define UNUSED __attribute__ ((unused))
#define CTASSERT(x) _Static_assert ((x), "CTASSERT")
#define XHYVE_PAGE_SIZE 0x1000
#define XHYVE_PAGE_MASK (XHYVE_PAGE_SIZE - 1)
#define XHYVE_PAGE_SHIFT 12
#define __aligned(x) __attribute__ ((aligned ((x))))
#define __packed __attribute__ ((packed))
#define nitems(x) (sizeof((x)) / sizeof((x)[0]))
#define powerof2(x)	((((x)-1)&(x))==0)
#define roundup2(x, y) (((x)+((y)-1))&(~((y)-1))) /* if y is powers of two */
#define nitems(x) (sizeof((x)) / sizeof((x)[0]))
#define min(x, y) (((x) < (y)) ? (x) : (y))

#define xhyve_abort(...) \
	do { \
		fprintf(stderr, __VA_ARGS__); \
		abort(); \
	} while (0)

#define xhyve_warn(...) \
	do { \
		fprintf(stderr, __VA_ARGS__); \
	} while (0)

#ifdef XHYVE_CONFIG_ASSERT
#define KASSERT(exp, msg) if (!(exp)) xhyve_abort msg
#define KWARN(exp, msg) if (!(exp)) xhyve_warn msg
#else
#define KASSERT(exp, msg) if (0) xhyve_abort msg
#define KWARN(exp, msg) if (0) xhyve_warn msg
#endif

#define FALSE 0
#define TRUE 1

#define XHYVE_PROT_READ 1
#define XHYVE_PROT_WRITE 2
#define XHYVE_PROT_EXECUTE 4

#define	VM_SUCCESS 0

/* sys/sys/types.h */
typedef	unsigned char u_char;
typedef	unsigned short u_short;
typedef	unsigned int u_int;
typedef	unsigned long u_long;

#ifdef __x86_64__
static inline void cpuid_count(uint32_t ax, uint32_t cx, uint32_t *p) {
	__asm__ __volatile__ ("cpuid"
		: "=a" (p[0]), "=b" (p[1]), "=c" (p[2]), "=d" (p[3])
		:  "0" (ax), "c" (cx));
}

static inline void do_cpuid(unsigned ax, unsigned *p) {
	__asm__ __volatile__ ("cpuid"
		: "=a" (p[0]), "=b" (p[1]), "=c" (p[2]), "=d" (p[3])
		:  "0" (ax));
}
#else
void cpuid_count(uint32_t ax, uint32_t cx, uint32_t *p);
static inline void do_cpuid(unsigned ax, unsigned *p) { cpuid_count(ax, 0, p); }
#endif

/* A device has written to the guest's memory; the engine for ARM hosts has to know (arm64/engine.c). */
#ifdef __aarch64__
void uvm_guest_written(uint64_t gpa, uint64_t len);
void uvm_host_written(const void *at, uint64_t len);
#else
#define uvm_guest_written(gpa, len) ((void)0)
#define uvm_host_written(at, len) ((void)0)
#endif

/* The local APIC's clock: vlapic.c's, or the engine's. */
#ifdef __aarch64__
#define UVM_APIC_HZ 1000000000ull
#else
#define UVM_APIC_HZ (128ull * 1024 * 1024)
#endif

/* Used to trigger a self-shutdown */
extern void push_power_button(void);

/* Error checking pthread mutex operations */
static inline void xpthread_mutex_init(pthread_mutex_t *mutex)
{
	int rc = pthread_mutex_init(mutex, NULL);
	if (__builtin_expect(rc != 0, 0))
		xhyve_abort("pthread_mutex_init failed: %d: %s\n",
			    rc, strerror(rc));
}

static inline void xpthread_mutex_lock(pthread_mutex_t *mutex)
{
	int rc = pthread_mutex_lock(mutex);
	if (__builtin_expect(rc != 0, 0))
		xhyve_abort("pthread_mutex_lock failed: %d: %s\n",
			    rc, strerror(rc));
}
static inline void xpthread_mutex_unlock(pthread_mutex_t *mutex)
{
	int rc = pthread_mutex_unlock(mutex);
	if (__builtin_expect(rc != 0, 0))
		xhyve_abort("pthread_mutex_unlock failed: %d: %s\n",
			    rc, strerror(rc));
}

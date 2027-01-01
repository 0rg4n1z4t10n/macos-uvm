/* What else of Apple's C library the engine's Swift part calls: its bridging header on Linux. */
#pragma once
#include <libkern/OSCacheControl.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define PTHREAD_MUTEX_POLICY_FIRSTFIT_NP 3
#define QOS_CLASS_USER_INTERACTIVE 0x21

static inline int pthread_mutexattr_setpolicy_np(pthread_mutexattr_t *_Nonnull a, int policy) { (void)a, (void)policy; return 0; }
static inline int pthread_set_qos_class_self_np(int qos, int relative) { (void)qos, (void)relative; return 0; }

static inline int pthread_cond_timedwait_relative_np(pthread_cond_t *_Nonnull c, pthread_mutex_t *_Nonnull m, const struct timespec *_Nonnull after) {
	struct timespec t;
	clock_gettime(CLOCK_REALTIME, &t);
	t.tv_sec += after->tv_sec + (t.tv_nsec + after->tv_nsec) / 1000000000;
	t.tv_nsec = (t.tv_nsec + after->tv_nsec) % 1000000000;
	return pthread_cond_timedwait(c, m, &t);
}

static inline bool OSAtomicCompareAndSwap32Barrier(int32_t old, int32_t new_, volatile int32_t *_Nonnull p) {
	return __atomic_compare_exchange_n(p, &old, new_, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
static inline int32_t OSAtomicAdd32Barrier(int32_t n, volatile int32_t *_Nonnull p) { return __atomic_add_fetch(p, n, __ATOMIC_SEQ_CST); }
static inline int32_t OSAtomicAnd32OrigBarrier(uint32_t mask, volatile uint32_t *_Nonnull p) {
	return (int32_t)__atomic_fetch_and(p, mask, __ATOMIC_SEQ_CST);
}

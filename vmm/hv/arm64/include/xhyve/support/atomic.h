#pragma once
/* FreeBSD's names for atomic operations, as the VMM uses them, for processors other than Intel's. Each is a full barrier, like Intel's locked instructions. */
#include <stdint.h>
#include <xhyve/support/misc.h>

#define mb() __atomic_thread_fence(__ATOMIC_SEQ_CST)
#define wmb() __atomic_thread_fence(__ATOMIC_RELEASE)
#define rmb() __atomic_thread_fence(__ATOMIC_ACQUIRE)

#define ATOMICS(NAME, TYPE) \
static inline void atomic_set_##NAME(volatile TYPE *p, TYPE v) { __atomic_fetch_or(p, v, __ATOMIC_SEQ_CST); } \
static inline void atomic_clear_##NAME(volatile TYPE *p, TYPE v) { __atomic_fetch_and(p, (TYPE)~v, __ATOMIC_SEQ_CST); } \
static inline void atomic_add_##NAME(volatile TYPE *p, TYPE v) { __atomic_fetch_add(p, v, __ATOMIC_SEQ_CST); } \
static inline void atomic_subtract_##NAME(volatile TYPE *p, TYPE v) { __atomic_fetch_sub(p, v, __ATOMIC_SEQ_CST); } \
static inline TYPE atomic_load_acq_##NAME(volatile TYPE *p) { return (__atomic_load_n(p, __ATOMIC_SEQ_CST)); } \
static inline void atomic_store_rel_##NAME(volatile TYPE *p, TYPE v) { __atomic_store_n(p, v, __ATOMIC_SEQ_CST); } \
static inline TYPE atomic_fetchadd_##NAME(volatile TYPE *p, TYPE v) { return (__atomic_fetch_add(p, v, __ATOMIC_SEQ_CST)); } \
static inline TYPE atomic_swap_##NAME(volatile TYPE *p, TYPE v) { return (__atomic_exchange_n(p, v, __ATOMIC_SEQ_CST)); } \
static inline TYPE atomic_readandclear_##NAME(volatile TYPE *p) { return (__atomic_exchange_n(p, 0, __ATOMIC_SEQ_CST)); } \
static inline int atomic_cmpset_##NAME(volatile TYPE *p, TYPE old, TYPE new_) { \
	return (__atomic_compare_exchange_n(p, &old, new_, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)); } \
static inline int atomic_testandset_##NAME(volatile TYPE *p, u_int bit) { \
	TYPE one = (TYPE)((TYPE)1 << (bit & (sizeof(TYPE) * 8 - 1))); \
	return ((__atomic_fetch_or(p, one, __ATOMIC_SEQ_CST) & one) != 0); }

ATOMICS(char, u_char)
ATOMICS(short, u_short)
ATOMICS(int, u_int)
ATOMICS(long, u_long)
ATOMICS(32, uint32_t)
ATOMICS(64, uint64_t)
#undef ATOMICS

#define atomic_cmpset_acq_int atomic_cmpset_int
#define atomic_cmpset_rel_int atomic_cmpset_int
#define atomic_cmpset_acq_long atomic_cmpset_long
#define atomic_cmpset_rel_long atomic_cmpset_long
#define atomic_set_acq_int atomic_set_int
#define atomic_set_rel_int atomic_set_int
#define atomic_clear_rel_int atomic_clear_int
#define atomic_add_acq_int atomic_add_int
#define atomic_subtract_rel_int atomic_subtract_int

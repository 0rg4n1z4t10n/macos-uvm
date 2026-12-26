/* cc_priv.h: helpers for the implementations: byte order, rounding, assertions. */
#ifndef UVM_CC_PRIV_H
#define UVM_CC_PRIV_H

#include <corecrypto/cc.h>

#define cc_assert(cond) ((void)0)
#define cc_static_assert(cond, why) _Static_assert(cond, why)

/* These stop at run time when the compiler knows the target and the length does not fit. */
#define cc_memcpy(to, from, nbytes) \
	__builtin___memcpy_chk(to, from, nbytes, __builtin_object_size(to, 1))
#define cc_memset(to, byte, nbytes) \
	__builtin___memset_chk(to, byte, nbytes, __builtin_object_size(to, 1))

/* CC_MAX_EVAL may evaluate an argument twice, so that it also works in an array size. */
#define CC_MAX_EVAL(x, y) ((x) > (y) ? (x) : (y))
#define CC_MIN(x, y) ({ \
	__typeof__(x) uvm_x = (x); \
	__typeof__(y) uvm_y = (y); \
	uvm_x < uvm_y ? uvm_x : uvm_y; \
})
#define cc_ceiling(num, unit) (((num) + (unit) - 1) / (unit))

CC_INLINE uint32_t
cc_load32_be(const uint8_t *from)
{
	uint32_t v;

	memcpy(&v, from, sizeof(v));
	return __builtin_bswap32(v);
}

CC_INLINE uint64_t
cc_load64_be(const uint8_t *from)
{
	uint64_t v;

	memcpy(&v, from, sizeof(v));
	return __builtin_bswap64(v);
}

CC_INLINE void
cc_store32_be(uint32_t v, uint8_t *to)
{
	v = __builtin_bswap32(v);
	memcpy(to, &v, sizeof(v));
}

CC_INLINE void
cc_store64_be(uint64_t v, uint8_t *to)
{
	v = __builtin_bswap64(v);
	memcpy(to, &v, sizeof(v));
}

CC_INLINE uint64_t
cc_load_le(const uint8_t *from)
{
	uint64_t v;

	memcpy(&v, from, sizeof(v));
	return v;
}

CC_INLINE void
cc_store_le(uint64_t v, uint8_t *to)
{
	memcpy(to, &v, sizeof(v));
}

#ifdef __cplusplus
extern "C" {
#endif

UVM_ATTR(noreturn) void cc_abort(const char *msg);
void cc_try_abort(const char *msg);
void cc_try_abort_if(bool cond, const char *msg);

#ifdef __cplusplus
}
#endif

#endif

/* cc_priv.h: helpers for the implementations, under the names the 2017 sources use. */
#ifndef UVM_CC_PRIV_H
#define UVM_CC_PRIV_H

#include <corecrypto/cc.h>

#define CC_MEMCPY(to, from, nbytes) memcpy(to, from, nbytes)
#define CC_MEMMOVE(to, from, nbytes) memmove(to, from, nbytes)
#define CC_MEMSET(to, byte, nbytes) memset(to, byte, nbytes)
#define ccdigest_copy_state(di, to, from) memcpy(to, from, (di)->state_size)
#define cc_zero(nbytes, to) memset(to, 0, nbytes)

#define CC_MIN(x, y) ({ \
	__typeof__(x) uvm_x = (x); \
	__typeof__(y) uvm_y = (y); \
	uvm_x < uvm_y ? uvm_x : uvm_y; \
})
#define CC_SWAP(x, y) do { \
	__typeof__(x) uvm_x = (x); \
	(x) = (y); \
	(y) = uvm_x; \
} while (0)

/* Unaligned big-endian access: the value or the variable comes first, the address second. */
#define CC_LOAD32_BE(var, from) do { \
	uint32_t uvm_v; \
	memcpy(&uvm_v, from, sizeof(uvm_v)); \
	(var) = __builtin_bswap32(uvm_v); \
} while (0)
#define CC_STORE32_BE(value, to) do { \
	uint32_t uvm_v = __builtin_bswap32(value); \
	memcpy(to, &uvm_v, sizeof(uvm_v)); \
} while (0)
#define CC_STORE64_BE(value, to) do { \
	uint64_t uvm_v = __builtin_bswap64(value); \
	memcpy(to, &uvm_v, sizeof(uvm_v)); \
} while (0)

#define CC_ROLc(value, n) __builtin_rotateleft32(value, n)
#define CC_RORc(value, n) __builtin_rotateright32(value, n)
#define cc_byte(value, n) ((uint8_t)((value) >> (8 * (n))))

/* 1 for anything but zero, without a branch. */
#define HEAVISIDE_STEP_UINT8(result, value) ((result) = (uint8_t)((0xffU + (uint8_t)(value)) >> 8))

CC_INLINE void
cc_xor(size_t nbytes, void *to, const void *a, const void *b)
{
	for (size_t i = 0; i < nbytes; i++) {
		((uint8_t *)to)[i] = ((const uint8_t *)a)[i] ^ ((const uint8_t *)b)[i];
	}
}

#ifdef __cplusplus
extern "C" {
#endif

void cc_try_abort(const char *msg, ...);

#ifdef __cplusplus
}
#endif

#endif

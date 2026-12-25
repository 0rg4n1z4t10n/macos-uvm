
/* The same helpers under the names and in the form that xnu-6153 uses. */
#ifndef UVM_CC_PRIV_6153_H
#define UVM_CC_PRIV_6153_H

#include <stdarg.h>

#define CC_LOAD32_BE(var, from) ((var) = cc_load32_be((const uint8_t *)(from)))
#define CC_STORE32_BE(value, to) cc_store32_be((uint32_t)(value), (uint8_t *)(to))
#define CC_STORE64_BE(value, to) cc_store64_be((uint64_t)(value), (uint8_t *)(to))
#define CC_RORc(value, count) __builtin_rotateright32(value, count)

/* to = from != 0, without a branch */
#define CC_HEAVISIDE_STEP(to, from) \
	do { \
		uint64_t uvm_v = (uint64_t)(from); \
		(to) = (__typeof__(to))((uvm_v | (0 - uvm_v)) >> 63); \
	} while (0)

#endif

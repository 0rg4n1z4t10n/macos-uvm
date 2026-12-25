/* cc.h: types and helpers shared by all of the crypto interfaces. */
#ifndef UVM_CC_H
#define UVM_CC_H

#include <corecrypto/cc_config.h>
#include <corecrypto/cc_error.h>

#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

/* Bounds annotations mean something only to a compiler with -fbounds-safety. */
#if __has_feature(bounds_safety) || __has_feature(bounds_attributes)
#include <ptrcheck.h>
#define CC_PTRCHECK_CAPABLE_HEADER() __ptrcheck_abi_assume_single()
#define cc_counted_by(n) __counted_by(n)
#define cc_ended_by(end) __ended_by(end)
#define cc_indexable __indexable
#define cc_sized_by(nbytes) __sized_by(nbytes)
#define cc_unsafe_forge_bidi_indexable(p, nbytes) __unsafe_forge_bidi_indexable(void *, p, nbytes)
#define cc_unsafe_indexable __unsafe_indexable
#else
#define CC_PTRCHECK_CAPABLE_HEADER()
#define cc_counted_by(n)
#define cc_ended_by(end)
#define cc_indexable
#define cc_sized_by(nbytes)
#define cc_unsafe_forge_bidi_indexable(p, nbytes) (p)
#define cc_unsafe_indexable
#endif

#define CC_SPTR(owner, member) member

/*
 * A context is an array of a small opaque type, long enough for the size that
 * an implementation asks for at run time.
 */
#define cc_ctx_n(type, nbytes) (((nbytes) + sizeof(type) - 1) / sizeof(type))
#define cc_ctx_sizeof(type, nbytes) (cc_ctx_n(type, nbytes) * sizeof(type))
#define cc_ctx_decl(type, nbytes, name) \
	_Pragma("GCC diagnostic push") \
	_Pragma("GCC diagnostic ignored \"-Wvla\"") \
	type name[cc_ctx_n(type, nbytes)]; \
	_Pragma("GCC diagnostic pop")

/* The .impl field: which implementation a descriptor belongs to. */
typedef enum cc_impl {
	CC_IMPL_UNKNOWN = 0,
	CC_IMPL_SHA256_LTC = 1,
	CC_IMPL_AES_XTS_GENERIC = 21,
} cc_impl_t;

#ifdef __cplusplus
extern "C" {
#endif

void cc_clear(size_t nbytes, void *cc_sized_by(nbytes) buf);
/* 0 when equal; the time taken depends on the length alone. */
int cc_cmp_safe(size_t nbytes, const void *cc_sized_by(nbytes) a, const void *cc_sized_by(nbytes) b);

#ifdef __cplusplus
}
#endif

#endif

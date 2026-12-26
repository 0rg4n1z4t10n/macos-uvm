/* cc_config.h: which environment the crypto interfaces are built for, and compiler attributes. */
#ifndef UVM_CC_CONFIG_H
#define UVM_CC_CONFIG_H

#ifndef __has_feature
#define __has_feature(x) 0
#endif

#ifdef KERNEL
#define CC_KERNEL 1
#else
#define CC_KERNEL 0
#endif

#ifdef XNU_KERNEL_PRIVATE
#define CC_XNU_KERNEL_PRIVATE 1
#else
#define CC_XNU_KERNEL_PRIVATE 0
#endif

#ifdef __APPLE__
#define CC_DARWIN 1
#define CC_LINUX 0
#else
#define CC_DARWIN 0
#define CC_LINUX 1
#endif

#define CC_BUILT_FOR_TESTING 0
#define CC_EFI 0
#define CC_IBOOT 0
#define CC_INTERNAL_SDK 0
#define CC_RTKIT 0
#define CC_RTKITROM 0
#define CC_SGX 0
#define CC_SPTM 0
#define CC_TXM 0
#define CC_USE_L4 0

#define CC_HAS_EXPLICIT_BZERO 0
#define CC_HAS_MEMSET_S CC_DARWIN
#define CC_HAS_SECUREZEROMEMORY 0
#define CC_PROVIDES_ABORT 1

#define CORECRYPTO_DEBUG 0
#define CORECRYPTO_DEBUG_ENABLE_CC_REQUIRE_PRINTS 0
#define CC_CACHE_DESCRIPTORS 1
#define CC_FIPSPOST_TRACE 0
#define CC_SMALL_CODE 0
#define CC_USE_HEAP_FOR_WORKSPACE 1

/* Portable C only: no assembly implementations, no data-independent-timing switch. */
#define CC_USE_ASM 0
#define CC_ARM_FEATURE_SHA512 0
#define CC_DIT_MAYBE_SUPPORTED 0
#define CCAES_ARM_ASM 0
#define CCAES_INTEL_ASM 0
#define CCSHA2_VNG_ARM 0
#define CCSHA2_VNG_INTEL 0
#define CCSHA256_ARMV6M_ASM 0

#ifndef __LP64__
#error "these headers describe the 64-bit interface only"
#endif
#define CCN_UNIT_SIZE 8
#define CC_DUNIT_SUPPORTED 1

#define UVM_ATTR(...) __attribute__((__VA_ARGS__))
#define CC_ALIGNED(n) UVM_ATTR(aligned(n))
#define CC_CONST UVM_ATTR(const)
#define CC_INLINE static inline
#define CC_NONNULL(which) UVM_ATTR(nonnull which)
#define CC_NONNULL_ALL UVM_ATTR(nonnull)
#define CC_PURE UVM_ATTR(pure)
#define CC_SENTINEL UVM_ATTR(sentinel)
#define CC_UNLIKELY(cond) __builtin_expect((cond) ? 1 : 0, 0)
#define CC_UNUSED UVM_ATTR(unused)
#define CC_WARN_RESULT UVM_ATTR(warn_unused_result)
#define __cc_printflike(fmt, args) UVM_ATTR(format(printf, fmt, args))

#endif

#pragma once
#define __APPLE__ 1
#define __MACH__ 1
#include <stdint.h>
#include <stddef.h>

#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>
#include <sys/types.h>
#define __ptrcheck_unavailable
#define __single
#define __unsafe_indexable
#define __counted_by(x)
#define __sized_by(x)
#define __ptrcheck_abi_assume_single()
#define __kernel_ptr_semantics
#define __enum_decl(n,t,...) typedef enum __VA_ARGS__ n
#define __options_decl(n,t,...) typedef t n; enum __VA_ARGS__
#define __enum_closed_decl(n,t,...) typedef enum __VA_ARGS__ n
#define __options_closed_decl(n,t,...) typedef t n; enum __VA_ARGS__
#define __enum_attr
#define __const
#define __unused __attribute__((unused))
#define __probable(x) (x)
#define __improbable(x) (x)
#define __BEGIN_DECLS
#define __END_DECLS
#define __result_use_check
typedef uint32_t mach_port_name_t; typedef uint32_t mach_port_t;typedef uint32_t __darwin_natural_t; typedef uint32_t __darwin_mach_port_t; typedef uint32_t __darwin_mach_port_name_t;

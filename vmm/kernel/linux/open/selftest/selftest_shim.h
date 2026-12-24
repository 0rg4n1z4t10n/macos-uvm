/* selftest_shim.h: host replacements for the kernel headers the shims include. */
#ifndef UVM_SELFTEST_SHIM_H
#define UVM_SELFTEST_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

#define __unused __attribute__((unused))
#define __enum_decl(name, type, ...) typedef type name; enum __VA_ARGS__
#define __BEGIN_DECLS
#define __END_DECLS
#define MAX_CPUS 64
#define TRUE 1
#define FALSE 0

#ifndef __clang__
#define __builtin_readcyclecounter __builtin_ia32_rdtsc
#endif

typedef int boolean_t;
typedef unsigned char Boolean;
typedef int kern_return_t;

#define SECURITY_READ_ONLY_LATE(type) type
#define OSCompareAndSwapPtr(old, new, p) __sync_bool_compare_and_swap(p, old, new)

#define panic(...) do { \
	fprintf(stderr, "panic: " __VA_ARGS__); \
	fputc('\n', stderr); \
	abort(); \
} while (0)

struct cckprng_ctx;
struct cckprng_funcs;
void register_and_init_prng(struct cckprng_ctx *ctx, const struct cckprng_funcs *funcs);
void read_frandom(void *buffer, unsigned len);
boolean_t ml_set_interrupts_enabled(boolean_t enable);

#endif

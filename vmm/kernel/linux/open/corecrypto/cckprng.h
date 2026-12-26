/* cckprng.h: the kernel random number generator that a provider registers with XNU. */
#ifndef UVM_CCKPRNG_H
#define UVM_CCKPRNG_H

#include <corecrypto/cc.h>

#define CCKPRNG_ENTROPY_SIZE 64
#define CCKPRNG_GENERATE_MAX_NBYTES 256

/* XNU only passes it around; its contents belong to the provider. */
struct cckprng_ctx;

/* Takes the size of the buffer, gives the bytes written; returns the number of samples behind them. */
typedef int32_t (*cckprng_getentropy)(size_t *nbytes, void *buf, void *arg);

struct cckprng_funcs {
	void (*init)(struct cckprng_ctx *ctx, size_t seed_nbytes, const void *seed,
	    size_t nonce_nbytes, const void *nonce, cckprng_getentropy getentropy, void *arg);
	void (*initgen)(struct cckprng_ctx *ctx, unsigned gen);
	void (*reseed)(struct cckprng_ctx *ctx, size_t nbytes, const void *seed);
	void (*refresh)(struct cckprng_ctx *ctx);
	void (*generate)(struct cckprng_ctx *ctx, unsigned gen, size_t nbytes, void *out);
	void (*init_with_getentropy)(struct cckprng_ctx *ctx, unsigned max_gens, size_t seed_nbytes,
	    const void *seed, size_t nonce_nbytes, const void *nonce, cckprng_getentropy getentropy,
	    void *arg);
};

#endif

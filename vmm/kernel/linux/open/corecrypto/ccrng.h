/* ccrng.h: a random number generator is an object that starts with its generate function. */
#ifndef UVM_CCRNG_H
#define UVM_CCRNG_H

#include <corecrypto/cc.h>

struct ccrng_state {
	int (*generate)(struct ccrng_state *rng, size_t nbytes, void *out);
};

#define ccrng_generate(rng, nbytes, out) ((rng)->generate((rng), (nbytes), (out)))

#endif

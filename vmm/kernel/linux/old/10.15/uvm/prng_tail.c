/* From here on: what replaces the end of ../../open/uvm_prng.c for xnu-6153, which hands over a buffer instead of a function. */

static struct {
	const uint8_t *pool;
	const uint32_t *samples;
	size_t size;
} uvm_pool;

static int32_t
pool_entropy(size_t *nbytes, void *buf, __unused void *arg)
{
	size_t n = *nbytes < uvm_pool.size ? *nbytes : uvm_pool.size;

	memcpy(buf, uvm_pool.pool, n);
	*nbytes = n;
	return (int32_t)(*uvm_pool.samples & INT32_MAX);
}

static void
prng_init_with_pool(struct cckprng_ctx *ctx, unsigned max_gens, size_t pool_nbytes, const void *pool,
    const uint32_t *pool_samples, size_t seed_nbytes, const void *seed, size_t nonce_nbytes, const void *nonce)
{
	uvm_pool.pool = pool;
	uvm_pool.samples = pool_samples;
	uvm_pool.size = pool_nbytes;
	prng_init_with_getentropy(ctx, max_gens, seed_nbytes, seed, nonce_nbytes, nonce, pool_entropy, NULL);
}

static const struct cckprng_funcs uvm_prng_funcs = {
	.init = prng_init_with_pool,
	.initgen = prng_initgen,
	.reseed = prng_reseed,
	.refresh = prng_refresh,
	.generate = prng_generate,
};

/* read_frandom() also works before the generator is registered; read_random() does not. */
void
uvm_random(void *out, size_t len)
{
	uint8_t *dst = out;

	while (len > 0) {
		unsigned n = len < 4096 ? (unsigned)len : 4096;

		read_frandom(dst, n);
		dst += n;
		len -= n;
	}
}

void
uvm_prng_register(void)
{
	register_and_init_prng((struct cckprng_ctx *)&uvm_prng, &uvm_prng_funcs);
}

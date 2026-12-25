/* uvm_calls.c: the calls through a descriptor that corecrypto's headers of this age define inline, so xnu-6153 has no source for them. */
#include <string.h>
#include <kern/debug.h>
#include <corecrypto/cc_priv.h>
#include <corecrypto/ccdrbg.h>
#include <corecrypto/ccmode.h>

void
cc_try_abort(const char *msg)
{
	panic("%s", msg ? msg : "uvm_crypto: self-check failed");
}

int
cccbc_init(const struct ccmode_cbc *cbc, cccbc_ctx *ctx, size_t key_nbytes, const void *key)
{
	return cbc->init(cbc, ctx, key_nbytes, key);
}

int
cccbc_set_iv(const struct ccmode_cbc *cbc, cccbc_iv *to, const void *iv)
{
	if (iv != NULL) {
		memcpy(to, iv, cbc->block_size);
	} else {
		memset(to, 0, cbc->block_size);
	}
	return CCERR_OK;
}

int
cccbc_update(const struct ccmode_cbc *cbc, const cccbc_ctx *ctx, cccbc_iv *iv, size_t nblocks, const void *in, void *out)
{
	return cbc->cbc(ctx, iv, nblocks, in, out);
}

int
ccgcm_init(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t key_nbytes, const void *key)
{
	return gcm->init(gcm, ctx, key_nbytes, key);
}

int
ccgcm_set_iv(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t iv_nbytes, const void *iv)
{
	return gcm->set_iv(ctx, iv_nbytes, iv);
}

int
ccgcm_aad(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t nbytes, const void *aad)
{
	return gcm->gmac(ctx, nbytes, aad);
}

int
ccgcm_update(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t nbytes, const void *in, void *out)
{
	return gcm->gcm(ctx, nbytes, in, out);
}

int
ccgcm_finalize(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t tag_nbytes, void *tag)
{
	return gcm->finalize(ctx, tag_nbytes, tag);
}

int
ccgcm_reset(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx)
{
	return gcm->reset(ctx);
}

int
ccdrbg_init(const struct ccdrbg_info *drbg, struct ccdrbg_state *st, size_t entropy_nbytes, const void *entropy,
    size_t nonce_nbytes, const void *nonce, size_t ps_nbytes, const void *ps)
{
	return drbg->init(drbg, st, entropy_nbytes, entropy, nonce_nbytes, nonce, ps_nbytes, ps);
}

int
ccdrbg_generate(const struct ccdrbg_info *drbg, struct ccdrbg_state *st, size_t nbytes, void *out,
    size_t extra_nbytes, const void *extra)
{
	return drbg->generate(st, nbytes, out, extra_nbytes, extra);
}

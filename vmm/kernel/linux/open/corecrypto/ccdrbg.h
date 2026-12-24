/* ccdrbg.h: deterministic random bit generators (NIST SP 800-90A), HMAC_DRBG in particular. */
#ifndef UVM_CCDRBG_H
#define UVM_CCDRBG_H

#include <corecrypto/cc.h>
#include <corecrypto/ccdigest.h>

#define CCDRBG_MAX_ADDITIONALINPUT_SIZE (1U << 16)
#define CCDRBG_MAX_ENTROPY_SIZE (1U << 16)
#define CCDRBG_MAX_PSINPUT_SIZE (1U << 16)
#define CCDRBG_MAX_REQUEST_SIZE (1U << 16)
#define CCDRBG_RESEED_INTERVAL (1ULL << 48)

struct ccdrbg_state;

struct ccdrbg_info {
	size_t size;
	int (*init)(const struct ccdrbg_info *info, struct ccdrbg_state *st, size_t entropy_nbytes,
	    const void *entropy, size_t nonce_nbytes, const void *nonce, size_t ps_nbytes, const void *ps);
	int (*reseed)(struct ccdrbg_state *st, size_t entropy_nbytes, const void *entropy,
	    size_t extra_nbytes, const void *extra);
	int (*generate)(struct ccdrbg_state *st, size_t nbytes, void *out,
	    size_t extra_nbytes, const void *extra);
	void (*done)(struct ccdrbg_state *st);
	const void *custom;
	bool (*must_reseed)(const struct ccdrbg_state *st);
};

struct ccdrbg_nisthmac_custom {
	const struct ccdigest_info *di;
	int strictFIPS;
};

#ifdef __cplusplus
extern "C" {
#endif

/* Fills in *made; the hash and the reseeding policy come from *with, which has to stay around. */
void ccdrbg_factory_nisthmac(struct ccdrbg_info *made, const struct ccdrbg_nisthmac_custom *with);

size_t ccdrbg_context_size(const struct ccdrbg_info *drbg);
int ccdrbg_init(const struct ccdrbg_info *drbg, struct ccdrbg_state *st, size_t entropy_nbytes,
    const void *entropy, size_t nonce_nbytes, const void *nonce, size_t ps_nbytes, const void *ps);
bool ccdrbg_must_reseed(const struct ccdrbg_info *drbg, const struct ccdrbg_state *st);
int ccdrbg_reseed(const struct ccdrbg_info *drbg, struct ccdrbg_state *st, size_t entropy_nbytes,
    const void *entropy, size_t extra_nbytes, const void *extra);
int ccdrbg_generate(const struct ccdrbg_info *drbg, struct ccdrbg_state *st, size_t nbytes,
    void *out, size_t extra_nbytes, const void *extra);
void ccdrbg_done(const struct ccdrbg_info *drbg, struct ccdrbg_state *st);

#ifdef __cplusplus
}
#endif

#endif

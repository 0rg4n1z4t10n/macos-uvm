/* ccmode.h: block cipher modes: descriptors, contexts and the CBC and GCM calls. */
#ifndef UVM_CCMODE_H
#define UVM_CCMODE_H

#include <corecrypto/cc.h>
#include <corecrypto/ccn.h>

#define CCMODE_MAX_BLOCK_SIZE 16

#define UVM_OPAQUE(name) typedef struct { uint8_t b[16]; } CC_ALIGNED(16) name
UVM_OPAQUE(cccbc_ctx);
UVM_OPAQUE(cccbc_iv);
UVM_OPAQUE(ccccm_ctx);
UVM_OPAQUE(ccccm_nonce);
UVM_OPAQUE(cccfb8_ctx);
UVM_OPAQUE(cccfb_ctx);
UVM_OPAQUE(ccctr_ctx);
UVM_OPAQUE(ccecb_ctx);
UVM_OPAQUE(ccgcm_ctx);
UVM_OPAQUE(ccofb_ctx);
UVM_OPAQUE(ccomac_ctx);
UVM_OPAQUE(ccxts_ctx);
UVM_OPAQUE(ccxts_tweak);

#define cccbc_ctx_decl(nbytes, name) cc_ctx_decl(cccbc_ctx, nbytes, name)
#define cccbc_ctx_clear(nbytes, name) cc_clear(nbytes, name)
#define cccbc_iv_decl(nbytes, name) cc_ctx_decl(cccbc_iv, nbytes, name)
#define ccecb_ctx_decl(nbytes, name) cc_ctx_decl(ccecb_ctx, nbytes, name)
#define ccgcm_ctx_decl(nbytes, name) cc_ctx_decl(ccgcm_ctx, nbytes, name)
#define ccgcm_ctx_clear(nbytes, name) cc_clear(nbytes, name)
#define ccxts_ctx_decl(nbytes, name) cc_ctx_decl(ccxts_ctx, nbytes, name)
#define ccxts_tweak_decl(nbytes, name) cc_ctx_decl(ccxts_tweak, nbytes, name)

struct ccmode_ecb {
	size_t size;
	size_t block_size;
	int (*init)(const struct ccmode_ecb *ecb, ccecb_ctx *ctx, size_t key_nbytes, const void *key);
	int (*ecb)(const ccecb_ctx *ctx, size_t nblocks, const void *in, void *out);
	void (*roundkey)(const ccecb_ctx *ctx, unsigned round, void *key);
	cc_impl_t impl;
};

struct ccmode_cbc {
	size_t size;
	size_t block_size;
	int (*init)(const struct ccmode_cbc *cbc, cccbc_ctx *ctx, size_t key_nbytes, const void *key);
	int (*cbc)(const cccbc_ctx *ctx, cccbc_iv *iv, size_t nblocks, const void *in, void *out);
	const void *custom;
};

typedef const struct ccmode_cbc *uvm_cbc_getter(void);

struct ccmode_ctr {
	size_t size;
	size_t block_size;
	size_t ecb_block_size;
	int (*init)(const struct ccmode_ctr *ctr, ccctr_ctx *ctx, size_t key_nbytes, const void *key,
	    const void *iv);
	int (*setctr)(const struct ccmode_ctr *ctr, ccctr_ctx *ctx, const void *counter);
	int (*ctr)(ccctr_ctx *ctx, size_t nbytes, const void *in, void *out);
	const void *custom;
};

struct ccmode_xts {
	size_t size;
	size_t tweak_size;
	size_t block_size;
	int (*init)(const struct ccmode_xts *xts, ccxts_ctx *ctx, size_t key_nbytes,
	    const void *data_key, const void *tweak_key);
	void (*key_sched)(const struct ccmode_xts *xts, ccxts_ctx *ctx, size_t key_nbytes,
	    const void *data_key, const void *tweak_key);
	int (*set_tweak)(const ccxts_ctx *ctx, ccxts_tweak *tweak, const void *iv);
	void *(*xts)(const ccxts_ctx *ctx, ccxts_tweak *tweak, size_t nblocks, const void *in, void *out);
	const void *custom;
	const void *custom1;
	cc_impl_t impl;
};

/* NIST SP 800-38D; the text limit is 2^39 - 256 bits. */
#define CCGCM_BLOCK_NBYTES 16
#define CCGCM_IV_NBYTES 12
#define CCGCM_TEXT_MAX_NBYTES ((1ULL << 36) - 32)

#define CCMODE_GCM_ENCRYPTOR 0x3e29db
#define CCMODE_GCM_DECRYPTOR 0x13337

struct ccmode_gcm {
	size_t size;
	int encdec;
	size_t block_size;
	int (*init)(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t key_nbytes, const void *key);
	int (*set_iv)(ccgcm_ctx *ctx, size_t iv_nbytes, const void *iv);
	int (*gmac)(ccgcm_ctx *ctx, size_t nbytes, const void *aad);
	int (*gcm)(ccgcm_ctx *ctx, size_t nbytes, const void *in, void *out);
	int (*finalize)(ccgcm_ctx *ctx, size_t tag_nbytes, void *tag);
	int (*reset)(ccgcm_ctx *ctx);
	const void *custom;
};

struct ccmode_ccm;
struct ccmode_cfb;
struct ccmode_cfb8;
struct ccmode_ofb;
struct ccmode_omac;

#ifdef __cplusplus
extern "C" {
#endif

size_t cccbc_context_size(const struct ccmode_cbc *cbc);
size_t cccbc_block_size(const struct ccmode_cbc *cbc);
int cccbc_init(const struct ccmode_cbc *cbc, cccbc_ctx *ctx, size_t key_nbytes,
    const void *cc_sized_by(key_nbytes) key);
int cccbc_copy_iv(cccbc_iv *cc_sized_by(nbytes) to, const void *cc_sized_by(nbytes) iv, size_t nbytes);
int cccbc_clear_iv(cccbc_iv *cc_sized_by(nbytes) iv, size_t nbytes);
int cccbc_set_iv(const struct ccmode_cbc *cbc, cccbc_iv *to, const void *iv);
int cccbc_update(const struct ccmode_cbc *cbc, const cccbc_ctx *ctx, cccbc_iv *iv, size_t nblocks,
    const void *cc_indexable in, void *cc_indexable out);
int cccbc_one_shot(const struct ccmode_cbc *cbc, size_t key_nbytes,
    const void *cc_sized_by(key_nbytes) key, const void *iv, size_t nblocks, const void *in, void *out);
int cccbc_one_shot_explicit(const struct ccmode_cbc *cbc, size_t key_nbytes, size_t iv_nbytes,
    size_t block_nbytes, size_t nblocks, const void *cc_sized_by(key_nbytes) key,
    const void *cc_sized_by(iv_nbytes) iv, const void *cc_sized_by(block_nbytes * nblocks) in,
    void *cc_sized_by(block_nbytes * nblocks) out);

size_t ccgcm_context_size(const struct ccmode_gcm *gcm);
size_t ccgcm_block_size(const struct ccmode_gcm *gcm);
int ccgcm_init(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t key_nbytes,
    const void *cc_sized_by(key_nbytes) key);
int ccgcm_init_with_iv(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t key_nbytes,
    const void *key, const void *iv);
int ccgcm_set_iv(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t iv_nbytes,
    const void *cc_sized_by(iv_nbytes) iv);
int ccgcm_inc_iv(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, void *iv);
int ccgcm_aad(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t nbytes,
    const void *cc_sized_by(nbytes) aad);
int ccgcm_gmac(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t nbytes,
    const void *cc_sized_by(nbytes) in);
int ccgcm_update(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t nbytes,
    const void *cc_sized_by(nbytes) in, void *cc_sized_by(nbytes) out);
int ccgcm_finalize(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t tag_nbytes,
    void *cc_sized_by(tag_nbytes) tag);
int ccgcm_reset(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx);
int ccgcm_one_shot(const struct ccmode_gcm *gcm, size_t key_nbytes, const void *key,
    size_t iv_nbytes, const void *iv, size_t aad_nbytes, const void *aad,
    size_t nbytes, const void *in, void *out, size_t tag_nbytes, void *tag);

/* For old callers that leave out the IV. */
int ccgcm_set_iv_legacy(const struct ccmode_gcm *gcm, ccgcm_ctx *ctx, size_t iv_nbytes, const void *iv);
int ccgcm_one_shot_legacy(const struct ccmode_gcm *gcm, size_t key_nbytes, const void *key,
    size_t iv_nbytes, const void *iv, size_t aad_nbytes, const void *aad,
    size_t nbytes, const void *in, void *out, size_t tag_nbytes, void *tag);

#ifdef __cplusplus
}
#endif

#endif

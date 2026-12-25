/* ccmode_gcm_internal.h: the portable GCM context and the steps that share it. */
#ifndef UVM_CCMODE_GCM_INTERNAL_H
#define UVM_CCMODE_GCM_INTERNAL_H

#include <corecrypto/ccmode.h>

/* .state and .flags of the context */
#define CCMODE_GCM_STATE_IV 1
#define CCMODE_GCM_STATE_AAD 2
#define CCMODE_GCM_STATE_TEXT 3
#define CCMODE_GCM_STATE_FINAL 4
#define CCGCM_FLAGS_INIT_WITH_IV 1

struct _ccmode_gcm_key {
	unsigned char H[16];
	unsigned char X[16];
	unsigned char Y[16];
	unsigned char Y_0[16];
	unsigned char buf[16];
	uint16_t state;
	uint16_t flags;
	uint32_t buf_nbytes;
	uint64_t aad_nbytes;
	uint64_t text_nbytes;
	const struct ccmode_ecb *ecb;
	void *ecb_key;
	int encdec;
	unsigned char u[] CC_ALIGNED(16);
};

#define _CCMODE_GCM_KEY(ctx) ((struct _ccmode_gcm_key *)(ctx))
#define CCMODE_GCM_KEY_H(ctx) (_CCMODE_GCM_KEY(ctx)->H)
#define CCMODE_GCM_KEY_X(ctx) (_CCMODE_GCM_KEY(ctx)->X)
#define CCMODE_GCM_KEY_Y(ctx) (_CCMODE_GCM_KEY(ctx)->Y)
#define CCMODE_GCM_KEY_Y_0(ctx) (_CCMODE_GCM_KEY(ctx)->Y_0)
#define CCMODE_GCM_KEY_PAD(ctx) (_CCMODE_GCM_KEY(ctx)->buf)
#define CCMODE_GCM_KEY_ECB(ctx) (_CCMODE_GCM_KEY(ctx)->ecb)
#define CCMODE_GCM_KEY_ECB_KEY(ctx) ((ccecb_ctx *)_CCMODE_GCM_KEY(ctx)->ecb_key)

/* Adds one to a big-endian number. */
void inc_uint(uint8_t *number, size_t nbytes);
void ccmode_gcm_update_pad(ccgcm_ctx *ctx);
void ccmode_gcm_aad_finalize(ccgcm_ctx *ctx);
void ccmode_gcm_mult_h(ccgcm_ctx *ctx, unsigned char *block);
void ccmode_gcm_gf_mult(const unsigned char *a, const unsigned char *b, unsigned char *out);
void ccmode_gcm_gf_mult_32(const unsigned char *a, const unsigned char *b, unsigned char *out);
void ccmode_gcm_gf_mult_64(const unsigned char *a, const unsigned char *b, unsigned char *out);

#endif

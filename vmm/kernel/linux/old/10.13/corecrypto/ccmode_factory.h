/* ccmode_factory.h: contexts of the portable modes and the CTR mode made from any block cipher. */
#ifndef UVM_CCMODE_FACTORY_H
#define UVM_CCMODE_FACTORY_H

#include <corecrypto/ccmode.h>

/* Behind each header: buffers of one block and the key of the block cipher. */
struct _ccmode_cbc_key {
	const struct ccmode_ecb *ecb;
	cc_unit u[];
};

struct _ccmode_ctr_key {
	const struct ccmode_ecb *ecb;
	size_t pad_offset;
	cc_unit u[];
};

struct _ccmode_xts_key {
	const struct ccmode_ecb *ecb;
	const struct ccmode_ecb *ecb_encrypt;
	cc_unit u[];
};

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
};

#define CCMODE_FACTORY_CTR_CRYPT(cipher) { \
	.size = sizeof(struct _ccmode_ctr_key) + 2 * ccn_sizeof_size((cipher)->block_size) + \
	    ccn_sizeof_size((cipher)->size), \
	.block_size = 1, \
	.ecb_block_size = (cipher)->block_size, \
	.init = ccmode_ctr_init, \
	.setctr = ccmode_ctr_setctr, \
	.ctr = ccmode_ctr_crypt, \
	.custom = (cipher), \
}

#ifdef __cplusplus
extern "C" {
#endif

int ccmode_ctr_init(const struct ccmode_ctr *ctr, ccctr_ctx *ctx, size_t key_nbytes, const void *key,
    const void *iv);
int ccmode_ctr_setctr(const struct ccmode_ctr *ctr, ccctr_ctx *ctx, const void *counter);
int ccmode_ctr_crypt(ccctr_ctx *ctx, size_t nbytes, const void *in, void *out);
void ccmode_factory_ctr_crypt(struct ccmode_ctr *made, const struct ccmode_ecb *cipher);

#ifdef __cplusplus
}
#endif

#endif

/* cchmac.h: HMAC (RFC 2104) over any ccdigest. */
#ifndef UVM_CCHMAC_H
#define UVM_CCHMAC_H

#include <corecrypto/ccdigest.h>

typedef struct cchmac_ctx {
	uint8_t b[1];
} CC_ALIGNED(8) *cchmac_ctx_t;

/*
 * A context is the inner hash's context, padded to 16 bytes, and after it the
 * outer hash's state once it has taken in the key.
 */
#define UVM_HMAC_OUTER(state_nbytes, block_nbytes) \
	((ccdigest_ctx_size(state_nbytes, block_nbytes) + 15) & ~(size_t)15)
#define cchmac_ctx_size(state_nbytes, block_nbytes) \
	(UVM_HMAC_OUTER(state_nbytes, block_nbytes) + (state_nbytes))
#define cchmac_di_size(di) cchmac_ctx_size((di)->state_size, (di)->block_size)

#define cchmac_ctx_decl(state_nbytes, block_nbytes, name) \
	cc_ctx_decl(struct cchmac_ctx, cchmac_ctx_size(state_nbytes, block_nbytes), name)
#define cchmac_di_decl(di, name) cc_ctx_decl(struct cchmac_ctx, cchmac_di_size(di), name)
#define cchmac_di_clear(di, name) cc_clear(cchmac_di_size(di), name)

#define cchmac_digest_ctx(di, hc) ((ccdigest_ctx_t)(void *)(hc)->b)
#define cchmac_istate(di, hc) ccdigest_state(di, cchmac_digest_ctx(di, hc))
#define cchmac_ostate(di, hc) \
	((ccdigest_state_t)(void *)((hc)->b + UVM_HMAC_OUTER((di)->state_size, (di)->block_size)))
#define cchmac_istate32(di, hc) ccdigest_u32(cchmac_istate(di, hc))
#define cchmac_ostate32(di, hc) ccdigest_u32(cchmac_ostate(di, hc))
#define cchmac_data(di, hc) ccdigest_data(di, cchmac_digest_ctx(di, hc))
#define cchmac_nbits(di, hc) ccdigest_nbits(di, cchmac_digest_ctx(di, hc))
#define cchmac_num(di, hc) ccdigest_num(di, cchmac_digest_ctx(di, hc))

#ifdef __cplusplus
extern "C" {
#endif

void cchmac_init(const struct ccdigest_info *di, cchmac_ctx_t hc, size_t key_nbytes, const void *key);
void cchmac_update(const struct ccdigest_info *di, cchmac_ctx_t hc, size_t nbytes, const void *in);
void cchmac_final(const struct ccdigest_info *di, cchmac_ctx_t hc, unsigned char *tag);
void cchmac(const struct ccdigest_info *di, size_t key_nbytes, const void *key,
    size_t nbytes, const void *in, unsigned char *tag);

#ifdef __cplusplus
}
#endif

#endif

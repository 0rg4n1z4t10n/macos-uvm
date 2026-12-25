/* ccdigest_priv.h: what hash implementations need beyond ccdigest.h. */
#ifndef UVM_CCDIGEST_PRIV_H
#define UVM_CCDIGEST_PRIV_H

#include <corecrypto/cc_priv.h>
#include <corecrypto/ccdigest.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The last step of SHA-1, SHA-224 and SHA-256: 64-byte blocks, big-endian length. */
void ccdigest_final_64be(const struct ccdigest_info *di, ccdigest_ctx_t dc, unsigned char *out);

#ifdef __cplusplus
}
#endif

#endif

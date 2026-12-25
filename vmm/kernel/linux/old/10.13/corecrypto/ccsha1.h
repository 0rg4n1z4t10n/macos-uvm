/* ccsha1.h: SHA-1 (FIPS 180-4): sizes and descriptors. */
#ifndef UVM_CCSHA1_H
#define UVM_CCSHA1_H

#include <corecrypto/ccdigest.h>

#define CCSHA1_BLOCK_SIZE 64
#define CCSHA1_OUTPUT_SIZE 20
#define CCSHA1_STATE_SIZE 20

#define ccoid_sha1_len 7

#ifdef __cplusplus
extern "C" {
#endif

extern const uint32_t ccsha1_initial_state[5];
extern const struct ccdigest_info ccsha1_eay_di;
uvm_digest_getter ccsha1_di;

#ifdef __cplusplus
}
#endif

#endif

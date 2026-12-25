/* ccsha2.h: SHA-2 sizes (FIPS 180-4), descriptors and the round constants. */
#ifndef UVM_CCSHA2_H
#define UVM_CCSHA2_H

#include <corecrypto/ccdigest.h>

#define CCSHA256_BLOCK_SIZE 64
#define CCSHA256_OUTPUT_SIZE 32
#define CCSHA256_STATE_SIZE 32
#define CCSHA384_OUTPUT_SIZE 48
#define CCSHA512_BLOCK_SIZE 128
#define CCSHA512_OUTPUT_SIZE 64
#define CCSHA512_STATE_SIZE 64

#define ccoid_sha256_len 11

#ifdef __cplusplus
extern "C" {
#endif

extern const uint32_t ccsha256_K[64];
extern const struct ccdigest_info ccsha256_ltc_di;
uvm_digest_getter ccsha256_di;

#ifdef __cplusplus
}
#endif

#endif

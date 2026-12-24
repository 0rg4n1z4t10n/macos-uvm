/* ccsha1.h: SHA-1 (FIPS 180-4): output size and descriptor. */
#ifndef UVM_CCSHA1_H
#define UVM_CCSHA1_H

#include <corecrypto/ccdigest.h>

#define CCSHA1_OUTPUT_SIZE 20

#ifdef __cplusplus
extern "C" {
#endif

uvm_digest_getter ccsha1_di;

#ifdef __cplusplus
}
#endif

#endif

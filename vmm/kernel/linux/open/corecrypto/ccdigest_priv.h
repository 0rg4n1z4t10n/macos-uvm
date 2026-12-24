/* ccdigest_priv.h: what hash implementations need beyond ccdigest.h. */
#ifndef UVM_CCDIGEST_PRIV_H
#define UVM_CCDIGEST_PRIV_H

#include <corecrypto/cc_priv.h>
#include <corecrypto/ccdigest.h>

#define ccdigest_copy_state(di, to, from) cc_memcpy(to, from, (di)->state_size)

#ifdef __cplusplus
extern "C" {
#endif

bool ccoid_equal(ccoid_t a, ccoid_t b);

#ifdef __cplusplus
}
#endif

#endif

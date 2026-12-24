/* ccpad.h: CBC with ciphertext stealing (NIST SP 800-38A addendum, CBC-CS3). */
#ifndef UVM_CCPAD_H
#define UVM_CCPAD_H

#include <corecrypto/ccmode.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef size_t uvm_cts3_crypt(const struct ccmode_cbc *cbc, cccbc_ctx *key, cccbc_iv *iv, size_t nbytes,
    const void *in, void *out);
uvm_cts3_crypt ccpad_cts3_encrypt, ccpad_cts3_decrypt;

#ifdef __cplusplus
}
#endif

#endif

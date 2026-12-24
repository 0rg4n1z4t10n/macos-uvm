/* ccaes.h: AES sizes and the CBC descriptors. */
#ifndef UVM_CCAES_H
#define UVM_CCAES_H

#include <corecrypto/ccmode.h>

#define CCAES_BLOCK_SIZE 16

#ifdef __cplusplus
extern "C" {
#endif

uvm_cbc_getter ccaes_cbc_encrypt_mode, ccaes_cbc_decrypt_mode;

#ifdef __cplusplus
}
#endif

#endif

/* ccdes.h: DES and triple DES, as the NFS Kerberos code uses them. */
#ifndef UVM_CCDES_H
#define UVM_CCDES_H

#include <corecrypto/ccmode.h>

#define CCDES_KEY_SIZE 8

#ifdef __cplusplus
extern "C" {
#endif

uvm_cbc_getter ccdes3_cbc_encrypt_mode, ccdes3_cbc_decrypt_mode;
void ccdes_key_set_odd_parity(void *key, unsigned long nbytes);

#ifdef __cplusplus
}
#endif

#endif

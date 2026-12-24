/* uvm_crypto.h: interfaces shared by the uvm kernel shims. */
#ifndef UVM_CRYPTO_H
#define UVM_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

void uvm_crypto_register(void);
void uvm_prng_register(void);
void uvm_pthread_register(void);
void uvm_trust_register(void);

void uvm_sha256(const void *data, size_t len, uint8_t out[32]);
void uvm_chacha20_block(const uint8_t key[32], uint32_t counter,
    const uint8_t nonce[12], uint8_t out[64]);
void uvm_wipe(void *p, size_t len);
void uvm_random(void *out, size_t len);

#endif

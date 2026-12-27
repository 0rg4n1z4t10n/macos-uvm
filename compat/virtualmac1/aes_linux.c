#include "aes.h"
#include <openssl/evp.h>

bool aes_crypt(bool encrypt, const uint8_t *key, unsigned key_len, const uint8_t *iv, const uint8_t *in, uint8_t *out, uint32_t len) {
    const EVP_CIPHER *kind = key_len == 32 ? (iv ? EVP_aes_256_cbc() : EVP_aes_256_ecb()) : key_len == 16 ? (iv ? EVP_aes_128_cbc() : EVP_aes_128_ecb()) : NULL;
    EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new();
    int n = 0;
    bool ok = kind && c && EVP_CipherInit_ex(c, kind, NULL, key, iv, encrypt) && EVP_CIPHER_CTX_set_padding(c, 0) && EVP_CipherUpdate(c, out, &n, in, (int)len) && (uint32_t)n == len;
    EVP_CIPHER_CTX_free(c);
    return ok;
}

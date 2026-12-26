/* cchkdf.h: HKDF (RFC 5869). */
#ifndef UVM_CCHKDF_H
#define UVM_CCHKDF_H

#include <corecrypto/ccdigest.h>

#ifdef __cplusplus
extern "C" {
#endif

int cchkdf_extract(const struct ccdigest_info *di, size_t salt_nbytes, const void *salt,
    size_t secret_nbytes, const void *secret, void *prk);
int cchkdf_expand(const struct ccdigest_info *di, size_t prk_nbytes, const void *prk,
    size_t info_nbytes, const void *info, size_t out_nbytes, void *out);
int cchkdf(const struct ccdigest_info *di, size_t secret_nbytes, const void *secret,
    size_t salt_nbytes, const void *salt, size_t info_nbytes, const void *info,
    size_t out_nbytes, void *out);

#ifdef __cplusplus
}
#endif

#endif

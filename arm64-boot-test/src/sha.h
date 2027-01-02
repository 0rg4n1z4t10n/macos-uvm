/* SHA-256 as macOS has it (CommonCrypto), or OpenSSL's where the tests build on Linux: sha256(bytes, length, out), or piece by piece. */
#pragma once

#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#define SHA256_CTX CC_SHA256_CTX
#define SHA256_Init CC_SHA256_Init
#define SHA256_Update(c, p, n) CC_SHA256_Update(c, p, (CC_LONG)(n))
#define SHA256_Final CC_SHA256_Final
#else
#define OPENSSL_SUPPRESS_DEPRECATED
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif

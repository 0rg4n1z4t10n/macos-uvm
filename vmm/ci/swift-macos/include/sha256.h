// CommonCrypto's SHA-256, written from macOS's manual pages.
#pragma once
#include <stdint.h>

typedef struct { uint32_t count[2], hash[8], wbuf[16]; } CC_SHA256_CTX;
int CC_SHA256_Init(CC_SHA256_CTX *context);
int CC_SHA256_Update(CC_SHA256_CTX *context, const void *data, uint32_t size);
int CC_SHA256_Final(unsigned char *digest, CC_SHA256_CTX *context);

#pragma once
#include <stddef.h>
#include <stdint.h>

enum { kCCSuccess = 0, kCCEncrypt = 0, kCCDecrypt = 1, kCCAlgorithmAES = 0, kCCOptionECBMode = 2 };
extern int32_t CCCrypt(uint32_t operation, uint32_t algorithm, uint32_t options, const void *key, size_t key_size, const void *iv, const void *in, size_t in_size, void *out, size_t room, size_t *moved);

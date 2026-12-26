#pragma once
#include <CoreFoundation/CoreFoundation.h>

typedef enum { COMPRESSION_LZ4 = 0x100, COMPRESSION_ZLIB = 0x205, COMPRESSION_LZFSE = 0x801 } compression_algorithm;
FRAMEWORK size_t compression_decode_buffer(uint8_t *to, size_t room, const uint8_t *from, size_t size, void *scratch, compression_algorithm);
FRAMEWORK size_t compression_encode_buffer(uint8_t *to, size_t room, const uint8_t *from, size_t size, void *scratch, compression_algorithm);

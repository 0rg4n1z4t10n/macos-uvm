#pragma once
#include "loader.h"

/* The first 20 bytes of the SHA-256 of a thin Mach-O's code directory. 0 on success. */
int code_hash(blob macho, uint8_t hash[20]);
/* A copy of a trust cache with one more entry; NULL data if it can't be read. */
blob trust_add(blob cache, const uint8_t hash[20]);

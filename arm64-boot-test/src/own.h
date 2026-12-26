#pragma once
#include "loader.h"

/* The first 20 bytes of the SHA-256 of a thin Mach-O's code directory. 0 on success. */
int code_hash(blob macho, uint8_t hash[20]);
/* A copy of a trust cache with one more entry; NULL data if it can't be read. */
blob trust_add(blob cache, const uint8_t hash[20]);
/* The part for arm64 processors of a Mach-O file, thin or universal; NULL data if it has none. */
blob arm64_part(blob file);
blob intel_part(blob file);
int cache_hash(blob file, uint8_t hash[20]);
/* A copy of A with B's entries. Those keep their hash and flags but not the rules on who may start a program from where: B's programs
 * then run from any volume. NULL data if one can't be read. */
blob trust_merge(blob a, blob b);

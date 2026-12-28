#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Takes one library out of a macOS 11 arm64e library cache and writes it as an ordinary library file, signed ad hoc. READ gives bytes of the cache file; HASH is what a trust cache lists. False, with the reason in WHY, if anything in the library isn't understood. */
typedef bool (*cache_reader)(void *ctx, uint64_t at, void *to, size_t n);
bool lift(cache_reader read, void *ctx, const char *path, const char *out, uint8_t hash[20], char why[200]);

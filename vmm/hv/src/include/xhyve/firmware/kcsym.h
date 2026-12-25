#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The address range from symbol NAME in the Mach-O at MH, a part of the collection KC, to the next symbol; false unless NAME is there once. */
bool kc_symbol_range(const uint8_t *kc, size_t kc_size, const uint8_t *mh, const char *name, uint64_t *start, uint64_t *end);
/* Before KC goes away: what kc_symbol_range() keeps from it. */
void kc_symbols_done(void);

#pragma once

#include <stddef.h>
#include <stdint.h>

/*
 * Makes a kernel collection usable without its __LINKEDIT segment (kcprep.c).
 *
 * GUEST: guest memory from address 0, with every other segment in place.
 * KC: the collection's file. HEADER: guest address of the collection's header.
 * Returns 0 when done. Otherwise nothing has changed, *why says the reason,
 * and the segment has to be loaded as usual.
 */
int kc_drop_linkedit(uint8_t *guest, size_t guest_size, const uint8_t *kc, size_t kc_size, uint64_t header, const char **why);

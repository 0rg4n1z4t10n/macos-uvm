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

/*
 * Takes the kexts for which GONE says so out of a loaded collection: their entries in its header and the fixups of the pages that only they
 * have, so the kernel doesn't go through either. LINK: guest address of __LINKEDIT, LINK_AT and LINK_SIZE: its place in the file.
 * Returns how many are out, or -1 with *why and nothing changed.
 */
int kc_leave_out(uint8_t *guest, size_t guest_size, uint64_t header, uint64_t link, uint64_t link_at, uint64_t link_size,
    int (*gone)(void *ctx, const char *bundle, size_t len), void *ctx, const char **why);

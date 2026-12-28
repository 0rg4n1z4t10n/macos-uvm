#pragma once
#include "../../src/pieces.h"

/* The disk inside a compressed disk image (UDIF), read as if it were a file: only the parts asked for are fetched and unpacked. IMAGE reads the .dmg, SIZE is its length. */
typedef struct udif udif;
udif *udif_open(piece_reader image, void *ctx, uint64_t size);
/* From the start of the partition with the APFS container. */
bool udif_read(void *udif, uint64_t at, void *to, size_t n);
void udif_close(udif *u);

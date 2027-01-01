#pragma once
#include <stdbool.h>
#include <stdint.h>

/* The guest's screen, 32 bits a dot without gaps between the lines: where it stands in the guest's memory. False without one. */
bool fbuf_screen(uint64_t *address, uint32_t *width, uint32_t *height);

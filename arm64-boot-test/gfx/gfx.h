#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    struct { uint64_t pa, len; uint32_t irq; } card, mapper;
    void *ram; /* the guest's memory */
    uint64_t ram_pa, ram_len;
    int width, height; /* of the one display, in pixels; 0: none is attached */
    int per_inch; /* its density; from about 200 on the guest draws two pixels for each point */
    void (*interrupt)(void *ctx, uint32_t irq);
    void *ctx;
    void (*frame)(void *surface); /* gets each new picture as an IOSurface; may be NULL */
    const char *picture; /* where gfx_finish leaves the frame with the most pixels that aren't black, as a PNG; may be NULL */
    /* The guest's pointer, a CGImage in pixels and its hot spot, or NULL for none. With this set the pictures come without a pointer. */
    void (*pointer)(void *image, int hot_x, int hot_y);
} gfx_config;

/* The graphics card of Apple's own virtual machines: the guest's driver talks to Apple's ParavirtualizedGraphics framework, which draws on
 * this Mac's GPU. Once per process; 0 or -1. */
int gfx_start(const gfx_config *c);
/* Offers the guest another size of its display, in pixels, while it runs. */
void gfx_resize(int width, int height);
/* False when the address isn't one of the card's. */
bool gfx_access(uint64_t pa, unsigned size, bool write, uint64_t *value);
/* Writes the picture and says how much of it isn't black. */
void gfx_finish(void);
/* Frames that the guest has shown so far. */
unsigned long gfx_frames(void);

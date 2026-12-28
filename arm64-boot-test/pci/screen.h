#pragma once
#include <stdbool.h>
#include <stdint.h>

/* A plain screen for macOS versions without a Metal driver for a VM (11.0 to 11.3): Apple's AppleVirtualGraphics.kext, in every macOS 11, drives the PCI device 1234:1111 of QEMU, "bochs-display". What that device is like was read
 * from QEMU's docs/specs/standard-vga.rst and from what Apple's driver asks for. The picture is memory that the guest writes directly. */
#define SCREEN_SLOT 8 /* on the bus of pci.h, above its devices; the A12Z's port shows eight functions, so it's the last */

typedef struct {
    int width, height, per_inch;
    uint64_t ecam;
    uint64_t bus; /* where address 0 of the bus lies for the guest's processors */
    /* Shows the guest LEN bytes of memory at PA, for reading only or for writing too, or takes them away. */
    void (*map)(void *memory, uint64_t pa, uint64_t len, bool there, bool writable);
} screen_config;

typedef struct { const uint8_t *pixels; int width, height, stride; } screen_view; /* 32 bits for each pixel: blue, green, red, nothing */

/* Once per process, before the guest starts; 0 or -1. */
int screen_start(const screen_config *c);
/* False when the address, as pci_access has it, isn't one of the screen's. */
bool screen_access(uint64_t pa, unsigned size, bool write, uint64_t *value);
/* The guest may not write to the picture at PA, a processor's address: true when it may from now on and should try again. */
bool screen_touched(uint64_t pa);
/* What the guest shows, when it has written to the picture since the last call; false when nothing is new. The next write is noticed again. */
bool screen_news(screen_view *v);

#pragma once
#include "loader.h"

/* m1n1, Asahi Linux' boot loader, unchanged, between our monitor and macOS's kernel. */
typedef struct {
    uint64_t entry_pa, bootargs_pa, frame_pa; /* where processor 0 starts and what it's told; the picture m1n1 draws on */
    int width, height;
} first_layout;

/* Puts IMAGE (m1n1.bin) into the free memory behind what boot_place left, with a copy of the kernel's arguments and device tree. 0 on success. */
int first_place(const machine *m, const boot_layout *l, uint8_t *ram, blob image, first_layout *out);

/* Its serial port, a Samsung one, whose registers lie where the PL011 that the VM's kernel uses has none of its own in use. The kernel's writes to 0 aren't for us. */
#define FIRST_STATUS 0x10
#define FIRST_OUT 0x20
#define FIRST_IN 0x24

/* TEXT gets what m1n1 prints. When it has nothing more to do and asks its port for work, it's told to start the kernel at ENTRY with ARGS; 0 leaves the port to first_send and RAW. */
void first_start(void (*text)(char), void (*raw)(uint8_t), uint64_t entry, uint64_t args);
bool first_port(uint64_t off, bool write, uint64_t *value); /* false: not one of its registers */
void first_send(const uint8_t *bytes, size_t len);
int first_state(void); /* 0 nothing yet, 1 it asked for work, 2 it was told to start the kernel, 3 it answered yes, -1 it answered no */

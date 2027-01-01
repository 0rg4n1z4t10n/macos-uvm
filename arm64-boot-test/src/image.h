#pragma once
#include "fetch.h"

/* Where the base's one volume starts in base.img, after the partition table. */
#define VOLUME_AT (1 << 20)

/* base.img, or the file given to use_base. */
NSString *base_image(void);
void use_base(NSString *path);
uint64_t base_size(void);
/* The kernel also trusts the programs listed in DISK.trust, if there is such a file. */
void also_trust(NSString *disk);
/* QEMU's virt machine. */
machine plain_machine(int cpus);
/* A copy of the recovery disk with PROGRAM as its first process, and a trust cache that lists it. */
int prepare(NSString *program);
/* The kernel as it lies in the guest's memory, so that a start can map it in place of unpacking it. */
int prepare_kernel(void);
bool kernel_prepared(void); /* whether the kernel laid out for mapping is there and made by this version */
/* Makes the machine's memory larger when the words ask for the base as a RAM disk. The guest counts the disk as its own memory. */
bool make_room(machine *m, const char *args);
/* Maps memory for the machine and puts all that the kernel needs in it. Words in ARGS that start with + are not for the kernel: +own starts the
 * prepared RAM disk, +base the base, mapped as a RAM disk, +base-disk the base on a disk device, +gfx keeps the
 * graphics card in the device tree, +node/property=number sets a value in the
 * device tree, +key-storage keeps the promise of a storage for the key store there, +no-storage lets the key store go on without it after
 * 50 ms, +sleep keeps Image4's waits, +sip leaves System Integrity Protection on. */
int load(const machine *m, const char *args, unsigned slide, uint64_t machine_id, bool map_disk, bool map_kernel, uint8_t **ram, boot_layout *l);
/* When the last load began, had its parts open and had them placed. */
extern double load_ms[3];

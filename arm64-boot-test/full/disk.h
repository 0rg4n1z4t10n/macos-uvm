#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Work on Apple's disk images and on APFS disks without opening them. 0 is right, and WHY tells what isn't. */
#include <stdbool.h>
/* The raw disk of a UDIF image; 1 if IN isn't one, which leaves no OUT. With FORGET it gives back what each piece of IN took once that is written, so IN is gone after it, also if it fails. */
int disk_unpack(const char *in, const char *out, bool forget, const char **why);
/* Gives back the room of these bytes of a file, whole blocks only. */
void file_forget(int fd, uint64_t from, uint64_t to);
int disk_bare(const char *path, const char **why); /* a disk with a partition table becomes its APFS partition alone */
/* The newest superblock of an APFS volume: gives the only volume of the disk that volume group, which diskutil asks for before it adds a Data volume, or the one called NAME that role, which
 * newfs_apfs gives only to an installer. Offsets from Apple File System Reference. */
int disk_group(const char *path, const uint8_t group[16], const char **why);
int disk_role(const char *path, const char *name, uint16_t role, const char **why);
int chunks_unpack(const char *in, const char *out, const char **why); /* the form "pbz?" of aa's archives; 1 if IN isn't one */
/* The certificate of that SHA-256 in FILE, such as macOS's list of roots, as PEM text. The caller frees it. */
char *find_certificate(const char *file, const uint8_t sum[32]);

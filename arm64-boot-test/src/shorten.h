#pragma once
#include "loader.h"

/* The kernel reads the descriptions of all its drivers at every start. This keeps a shorter list in a file of its own, which a start maps over Apple's in the placed kernel.
 * docs/apple-silicon/driver-list.md says what stays out and why. */

typedef struct { size_t bytes, was; } list_size;

/* The file's name: a hash of the kernel's header and of the code and the rules that shorten. False if this kernel has no such list. */
bool list_name(blob kernel, char name[64]);
/* Writes the file from a kernel in its place. 0 on success. */
int list_make(blob kernel, const uint8_t *placed, const char *path, list_size *size);
/* Maps the file, private to this process, over the list of a kernel in its place. NULL on success, else what is wrong; the list is then still Apple's. */
const char *list_map(blob kernel, const char *path, uint8_t *placed);

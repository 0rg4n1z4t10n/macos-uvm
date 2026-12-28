#pragma once
#include <stddef.h>
#include <stdint.h>

/* Joins a kernel and drivers of the same macOS, as they lie on its disk, into one kernel collection (MH_FILESET), as Apple's kmutil does. arm64e only.
 * PARTS[0] is the kernel. ABOUT is a driver's Info.plist as XML; a driver without a program has no EXE. SETS is the kernel's __LINKINFO,__symbolsets as XML. */
typedef struct {
    const char *id, *folder, *program; /* PROGRAM is relative to FOLDER */
    const uint8_t *exe;
    size_t exe_size;
    const char *about;
    size_t about_size;
    int loose; /* Functions that no driver of this macOS offers fail with ENODEV, where Apple's linker gives up. */
} join_part;

/* The caller frees the result. On NULL, NOTE says why; otherwise it counts what was done. */
uint8_t *join(const join_part *parts, int count, const char *sets, size_t sets_size, size_t *size, char *note, size_t room);

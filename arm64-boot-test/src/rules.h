#pragma once
#include "own.h"

#define RULES_LIBRARY "/usr/lib/uvm-rules.dylib"

/* Has the library that enters a sandbox load guest/rules.c in place of Apple's translator: changes that one path in each library cache of a base disk, the cache's list of page checksums with it, and
 * gives the checksums by which the kernel shall trust the changed files. Their number, or -1. */
int rules_point(uint8_t *disk, size_t len, uint8_t (*hashes)[20], int room);
/* 27.3.1's services and five apps have 90 KB. A rule that is another one at every start would add to the file each time, so it has an end. */
#define RULES_KEPT_MOST (4u << 20)
/* OLD with those of FRESH that it lacks; FRESH comes from a VM. NULL data if there's nothing new or no room. */
blob rules_add(blob old, blob fresh);

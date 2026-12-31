#pragma once
#include "own.h"

#define RULES_LIBRARY "/usr/lib/uvm-rules.dylib"

/* Changes the library caches of a base disk, each cache's list of page checksums with them, and gives the checksums by which the kernel shall trust the changed files. Their number, or -1.
 * CHANGE_RULES: the library that enters a sandbox loads guest/rules.c in place of Apple's translator, by one other path.
 * CHANGE_ORDER: in libdispatch before macOS 13, a worker that arrives may look at its queue before others see that it's no longer awaited. Whoever puts work into the queue in
 * that moment asks for no worker, and the work waits for ever. Apple's own cure from 13.0 on is one bit in one instruction ("acquire"), and this is the same.
 * CHANGE_SHADERS: on a graphics card, macOS 11's Core Image asks MetalPerformanceShaders whether it can use the card, without a look whether that framework is there. Recovery lacks
 * it, so the call goes to address 0 and the program ends. The answer is "no" now, in place of the call, and Core Image draws with its own shaders. */
enum { CHANGE_RULES = 1, CHANGE_ORDER = 2, CHANGE_SHADERS = 4 };
int caches_change(uint8_t *disk, size_t len, int what, uint8_t (*hashes)[20], int room);
/* 27.3.1's services and five apps have 90 KB. A rule that is another one at every start would add to the file each time, so it has an end. */
#define RULES_KEPT_MOST (4u << 20)
/* OLD with those of FRESH that it lacks; FRESH comes from a VM. NULL data if there's nothing new or no room. */
blob rules_add(blob old, blob fresh);

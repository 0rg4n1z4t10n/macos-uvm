#pragma once
#include <stddef.h>
/* machdep.tsc.frequency and hw.optional.avx1_0 only. */
int sysctlbyname(const char *name, void *old, size_t *oldlen, void *new, size_t newlen);

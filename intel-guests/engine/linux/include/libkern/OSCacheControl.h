#pragma once
#include <stddef.h>

static inline void sys_icache_invalidate(void *_Nonnull start, size_t size) {
	__builtin___clear_cache((char *)start, (char *)start + size);
}

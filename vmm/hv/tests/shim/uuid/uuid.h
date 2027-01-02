#pragma once
/* What net_vmnet.c uses of libuuid, for tests on Linux. */
#include <string.h>

typedef unsigned char uuid_t[16];
static inline int uuid_parse(const char *in, uuid_t u) { (void)in; memset(u, 0, sizeof(uuid_t)); return (0); }
static inline void uuid_generate_random(uuid_t u) { memset(u, 0, sizeof(uuid_t)); }

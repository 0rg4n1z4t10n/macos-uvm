#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    bool load, simd, writeback, sign, wide;
    unsigned size, count, rt[2], rn;
    int64_t offset;
} access_t;

/* The load and store forms that Hypervisor.framework reports without a syndrome. */
bool decode_access(uint32_t in, access_t *a);

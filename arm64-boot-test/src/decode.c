#include "decode.h"

static int64_t sext(uint32_t v, unsigned bits) { return (int64_t)((uint64_t)v << (64 - bits)) >> (64 - bits); }

bool decode_access(uint32_t in, access_t *a) {
    *a = (access_t){.simd = in >> 26 & 1, .load = in >> 22 & 1, .count = 1, .rt = {in & 31, in >> 10 & 31}, .rn = in >> 5 & 31, .wide = true};
    unsigned size = in >> 30, opc = in >> 22 & 3;
    if ((in >> 27 & 7) == 5) {
        unsigned mode = in >> 23 & 7;
        if (mode > 3 || size == 3) return false;
        a->count = 2;
        a->size = a->simd ? 4u << size : size == 2 ? 8 : 4;
        a->sign = !a->simd && size == 1;
        a->writeback = mode == 1 || mode == 3;
        a->offset = sext(in >> 15 & 0x7f, 7) * a->size;
        return true;
    }
    if ((in >> 27 & 7) != 7 || (in >> 25 & 1)) return false;
    if (!(in >> 24 & 1) && (in >> 21 & 1) && !(in >> 10 & 3)) return false;
    a->size = 1u << size;
    if (a->simd) {
        if (opc & 2) {
            if (size) return false;
            a->size = 16;
        }
    } else if (opc & 2) {
        if (size == 3) return false;
        a->load = a->sign = true;
        a->wide = opc == 2;
    }
    if (!(in >> 24 & 1) && !(in >> 21 & 1)) {
        a->writeback = in >> 10 & 1;
        a->offset = sext(in >> 12 & 0x1ff, 9);
    }
    return true;
}

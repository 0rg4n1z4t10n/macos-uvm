/* The A12Z's registers move to ones that the VM keeps (old/place.c). */
#include "../old/place.c"
#include <assert.h>
#include <stdio.h>

#define WRITE(which, x) (0xd5000000u | ((which) | 1u << 15) << 5 | (x))
#define READ(which, x) (WRITE(which, x) | 1u << 21)
enum { KEYS = CHIP_REG(3, 4, 15, 0, 4), RIGHTS = CHIP_REG(3, 4, 15, 2, 1), OTHER = CHIP_REG(3, 4, 15, 2, 0), COUNTER = CHIP_REG(3, 2, 15, 0, 0), FREE = CHIP_REG(3, 0, 13, 0, 7), USED = CHIP_REG(3, 3, 13, 0, 5), POINT = CHIP_REG(2, 0, 0, 5, 4) };

static uint32_t high(uint32_t w, int x) { return 0xf2a00000 | (w >> 16) << 5 | (uint32_t)x; }
static uint32_t low(uint32_t w, int x) { return 0xf2800000 | (w & 0xffff) << 5 | (uint32_t)x; }

int main(void) {
    static uint8_t k[0x1000];
    uint32_t *c = (uint32_t *)(k + 0x200), segment = LC_SEGMENT_64, size = 72, code = 4, one = 1;
    uint64_t at = 0x200, n = 0x100;
    memcpy(k + 16, &one, 4), memcpy(k + 32, &segment, 4), memcpy(k + 36, &size, 4), memcpy(k + 72, &at, 8), memcpy(k + 80, &n, 8), memcpy(k + 92, &code, 4);
    const uint32_t was[] = {WRITE(KEYS, 0), READ(KEYS, 1), 0x121f0021, 0x34ffffc1, high(WRITE(KEYS, 0), 9), low(WRITE(KEYS, 0), 9), WRITE(RIGHTS, 3), READ(OTHER, 4), READ(COUNTER, 5), WRITE(COUNTER, 5), READ(USED, 6), WRITE(POINT, 7), high(0x12345678, 9), low(0x12345678, 9)};
    memcpy(c, was, sizeof was);
    old_spares[0] = FREE, old_spares[1] = USED, old_spares[2] = POINT;
    assert(answer_inside(k, sizeof k) > 0);
    assert(c[0] == WRITE(FREE, 0) && c[1] == READ(FREE, 1));
    assert(c[2] == was[2] && c[3] == 0xd503201f); /* the wait for the key, two instructions after the read, is gone */
    assert(c[4] == high(WRITE(FREE, 0), 9) && c[5] == low(WRITE(FREE, 0), 9));
    assert(c[6] == WRITE(POINT, 3)); /* the kernel uses the second one itself */
    assert(c[7] == was[7]); /* no register left for this one: it still leaves the VM */
    assert(c[8] == 0xd2800005 && c[9] == 0xd503201f && c[10] == was[10] && c[11] == 0xd503201f && c[12] == was[12] && c[13] == was[13]);
    puts("registers inside the VM: ok");
    return 0;
}

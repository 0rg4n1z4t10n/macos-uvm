/* A kernel of a few instructions for check_swap.py: its code, changed by older_swaps, to stdout. */
#include "place.c"
#include <stdio.h>

int main(void) {
    enum { FILE_SIZE = 0x8000, TEXT = 0x4000 };
    static uint8_t k[FILE_SIZE];
    const uint32_t head[8] = {0xfeedfacf, 0x0100000c, 2, 12, 1, 72}, segment[2] = {LC_SEGMENT_64, 72};
    const uint64_t place[4] = {0xfffffe0007004000, TEXT, TEXT, FILE_SIZE - TEXT};
    memcpy(k, head, sizeof head), memcpy(k + 32, segment, 8), memcpy(k + 40, "__TEXT_EXEC", 11), memcpy(k + 56, place, 32);
    const uint32_t taker[] = {0xd503237f, 0xd100c3ff, 0xaa0203ea, 0xf109d15f, 0x54000061, 0x9100c3ff, 0xd65f0fff, 0xd4200000}; /* pacibsp; sub sp, sp, #0x30; mov x10, x2; cmp x10, #0x274; b.ne to the brk; add sp; retab; brk */
    memcpy(k + TEXT + 0x100, taker, sizeof taker);
    int done = older_swaps(k, sizeof k), again = older_swaps(k, sizeof k);
    fprintf(stderr, "taken %d, again %d\n", done, again);
    return fwrite(k + TEXT, 1, FILE_SIZE - TEXT, stdout) != FILE_SIZE - TEXT || !done || again;
}

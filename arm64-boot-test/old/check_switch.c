/* A kernel of a few instructions for check_switch.py: writes it, changed by answer_switch, to stdout. */
#include "place.c"
#include <stdio.h>

int main(void) {
    enum { FILE_SIZE = 0x8000, TEXT = 0x4000 };
    static uint8_t k[FILE_SIZE];
    uint32_t head[8] = {0xfeedfacf, 0x0100000c, 2, 12, 1, 72}, *code = (uint32_t *)(k + TEXT);
    memcpy(k, head, sizeof head);
    uint32_t c[2] = {0x19, 72}, prot[2] = {5, 5};
    uint64_t place[4] = {0xfffffe0007004000, 0x4000, TEXT, 0x4000};
    memcpy(k + 32, c, 8), memcpy(k + 40, "__TEXT_EXEC", 11), memcpy(k + 56, place, 32), memcpy(k + 88, prot, 8);
    code[0] = 0xd0000000, code[1] = 0x91000000, code[2] = 0xd518c000; /* the vectors of the early start: adrp x0; add; msr vbar_el1, x0 */
    for (int i = 0; i < 16; i++) code[(0x2000 + 0x80 * i) / 4] = 0x14000000;
    code[4] = 0x90000000, code[5] = 0x91000000 | 0x800 << 10, code[6] = 0x8b160000, code[7] = 0xcb170000, code[8] = 0xd518c000; /* the kernel's own, with two steps in between */
    for (int i = 0; i < 16; i++) code[(0x800 + 0x80 * i) / 4] = 0x14000000 | ((0x1000 - (0x800 + 0x80 * i)) / 4 & 0x3ffffff);
    code[0x1000 / 4] = 0xd4200000;                       /* where the kernel's own way goes on */
    code[0x1004 / 4] = 0xd51cf2e3, code[0x1008 / 4] = 0xd53cf2e4; /* the kernel's own uses */
    int done = answer_switch(k, sizeof k, CHIP_REG(3, 3, 13, 0, 7));
    fprintf(stderr, "answered %d, again %d\n", done, answer_switch(k, sizeof k, CHIP_REG(3, 3, 13, 0, 7)));
    return fwrite(k + TEXT, 1, 0x4000, stdout) != 0x4000 || !done;
}

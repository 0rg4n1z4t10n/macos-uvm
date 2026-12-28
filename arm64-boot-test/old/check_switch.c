/* A kernel of a few instructions for check_switch.py: writes its code and data to stdout, changed by answer_switch or, with an argument, by vm_answer_switch. */
#include "place.c"
#include <stdio.h>

static uint8_t *segment(uint8_t *at, const char *name, uint64_t va, uint64_t size, uint64_t file, uint32_t sections) {
    uint32_t c[2] = {0x19, 72 + 80 * sections}, prot[4] = {5, 5, sections, 0};
    uint64_t place[4] = {va, size, file, size};
    memcpy(at, c, 8), memcpy(at + 8, name, strlen(name)), memcpy(at + 24, place, 32), memcpy(at + 56, prot, 16);
    return at + 72;
}

int main(int argc, char **argv) {
    (void)argv;
    enum { FILE_SIZE = 0xc000, TEXT = 0x4000, KERNEL = 0x1000, DATA = 0x8000, KEPT = CHIP_REG(3, 3, 13, 0, 7) };
    const uint64_t base = 0xfffffe0007004000;
    static uint8_t k[FILE_SIZE];
    const uint32_t head[8] = {0xfeedfacf, 0x0100000c, 2, 12, 3, 72 * 2 + 56}, inner[8] = {0xfeedfacf, 0x0100000c, 2, 2, 1, 152}, entry[2] = {0x80000035, 56}, name = 32;
    const uint64_t kernel[2] = {base + KERNEL, KERNEL}, section[2] = {base + DATA, 0x123};
    uint32_t *code = (uint32_t *)(k + TEXT);
    memcpy(k, head, sizeof head);
    uint8_t *at = segment(segment(k + 32, "__TEXT", base, 0x4000, 0, 0), "__TEXT_EXEC", base + TEXT, 0x4000, TEXT, 0);
    memcpy(at, entry, 8), memcpy(at + 8, kernel, 16), memcpy(at + 24, &name, 4), memcpy(at + 32, "com.apple.kernel", 17);
    memcpy(k + KERNEL, inner, sizeof inner);
    memcpy(segment(k + KERNEL + 32, "__DATA", base + DATA, 0x4000, DATA, 1) + 32, section, 16);
    code[0] = 0xd0000000, code[1] = 0x91000000, code[2] = 0xd518c000; /* the vectors of the early start: adrp x0; add; msr vbar_el1, x0 */
    for (int i = 0; i < 16; i++) code[(0x2000 + 0x80 * i) / 4] = 0x14000000;
    code[4] = 0x90000000, code[5] = 0x91000000 | 0x800 << 10, code[6] = 0x8b160000, code[7] = 0xcb170000, code[8] = 0xd518c000; /* the kernel's own, with two steps in between */
    for (int i = 0; i < 16; i++) code[(0x800 + 0x80 * i) / 4] = 0x14000000 | ((0x1000 - (0x800 + 0x80 * i)) / 4 & 0x3ffffff);
    code[0x1000 / 4] = 0xd4200000; /* where the kernel's own way goes on */
    bool vm = argc > 1;
    if (!vm) code[0x1004 / 4] = 0xd51cf2e3, code[0x1008 / 4] = 0xd53cf2e4; /* the kernel's own uses */
    const uint32_t stores[] = {0x3904311f, 0xf9421288, 0xf900891f, 0xf9421288, 0xf9008d1f, 0xd65f03c0}; /* strb wzr, [x8, #0x10c]; ldr x8, [x20, #0x420]; str xzr, [x8, #0x110]; the same; str xzr, [x8, #0x118]; ret */
    if (vm) memcpy(code + 0x1100 / 4, stores, sizeof stores);
    int done = vm ? vm_answer_switch(k, sizeof k, KEPT) : answer_switch(k, sizeof k, KEPT, 0), again = vm ? vm_answer_switch(k, sizeof k, KEPT) : answer_switch(k, sizeof k, KEPT, 0);
    fprintf(stderr, "answered %d, again %d\n", done, again);
    return fwrite(k + TEXT, 1, FILE_SIZE - TEXT, stdout) != FILE_SIZE - TEXT || !done || again;
}

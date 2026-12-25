#pragma once

/* A menu entry's shortcut, as accessibility tells it: a character, or the number of a drawn key (the k...Glyph numbers of HIToolbox's Menus.h), and modifiers
 * where 1 is Shift, 2 Option, 4 Control and 8 "without Command". */
static inline unsigned short shortcut_key(int glyph) {
    if (glyph >= 0x6f && glyph <= 0x7a) return (unsigned short)(0xf704 + glyph - 0x6f); /* F1 to F12, NSF1FunctionKey and so on */
    switch (glyph) {
        case 0x02: case 0x03: return '\t';
        case 0x04: return 3;
        case 0x09: return ' ';
        case 0x0a: return 0xf728; /* forward delete */
        case 0x0b: case 0x0c: case 0x0d: return '\r';
        case 0x17: return 8;
        case 0x1b: return 0x1b;
        case 0x62: return 0xf72c; /* page up */
        case 0x64: return 0xf702; /* left */
        case 0x65: return 0xf703;
        case 0x66: return 0xf729; /* home */
        case 0x68: return 0xf700; /* up */
        case 0x69: return 0xf72b; /* end */
        case 0x6a: return 0xf701;
        case 0x6b: return 0xf72d;
    }
    return 0;
}

/* The same modifiers as NSEventModifierFlags. */
static inline unsigned long shortcut_modifiers(int m) {
    return (m & 1 ? 1ul << 17 : 0) | (m & 2 ? 1ul << 19 : 0) | (m & 4 ? 1ul << 18 : 0) | (m & 8 ? 0 : 1ul << 20);
}

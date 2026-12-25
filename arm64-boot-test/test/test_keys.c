/* Case A3 of docs/apple-silicon/window-tests.md: a menu entry's shortcut shows as in the app. */
#include <assert.h>
#include <stdio.h>
#include "../window/keys.h"

int main(void) {
    assert(shortcut_modifiers(0) == 1ul << 20);                             /* Cmd+N */
    assert(shortcut_modifiers(1) == (1ul << 20 | 1ul << 17));               /* Shift+Cmd+N */
    assert(shortcut_modifiers(2 | 4) == (1ul << 20 | 1ul << 19 | 1ul << 18));
    assert(shortcut_modifiers(8) == 0);                                     /* a function key alone */
    assert(shortcut_key(0x6f) == 0xf704 && shortcut_key(0x7a) == 0xf70f);   /* F1, F12 */
    assert(shortcut_key(0x68) == 0xf700 && shortcut_key(0x6a) == 0xf701);
    assert(!shortcut_key(0) && !shortcut_key(0x100));
    puts("shortcut tests passed");
}

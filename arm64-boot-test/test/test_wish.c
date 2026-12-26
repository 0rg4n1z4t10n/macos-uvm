/* Case H2 of docs/apple-silicon/window-tests.md: only the fixed words are taken, not too often, and a VM that keeps ending isn't started forever. */
#include <assert.h>
#include <stdio.h>
#include "../src/wish.h"

int main(void) {
    static const char *const names[] = {"usual", "full", "whole"};
    assert(wish("usual", names, 3) == 0 && wish("full\n", names, 3) == 1 && wish("whole\n", names, 3) == 2 && wish("picture\n", names, 3) == WISH_PICTURE);
    assert(wish("", names, 3) == WISH_NONE && wish("\n", names, 3) == WISH_NONE);
    static const char *const no[] = {"usua", "usuall", "Usual", " usual", "usual ", "usual\n\n", "full usual", "full\nusual", "full;ls", "full /tmp", "picture /tmp/x", "picture\n/", "pictures", "../full",
                                     "$(ls)", "%s%n", "0", "-1", "\x01", "full\r\n"};
    for (size_t i = 0; i < sizeof no / sizeof *no; i++) assert(wish(no[i], names, 3) == WISH_REFUSED);
    allowance a = {2, 3, 0, 0};
    assert(may(&a, 100) && !may(&a, 101) && !may(&a, 101.9) && may(&a, 102) && may(&a, 110) && !may(&a, 200) && a.used == 3);
    int quick = 0, last = 0, tries = 0;
    for (int t; (t = comes_back_after(10, &quick)) >= 0; last = t, tries++) assert(t > last);
    assert(tries == 6 && last == 160);
    quick = 3;
    assert(comes_back_after(500, &quick) == 2 && !quick);
    puts("wishes: ok");
}

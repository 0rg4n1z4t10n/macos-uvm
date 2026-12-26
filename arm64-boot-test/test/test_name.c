#include <assert.h>
#include <stdio.h>
#include "../window/name.h"

int main(void) {
    char wide[120];
    memset(wide, 'a', sizeof wide - 1), wide[sizeof wide - 1] = 0;
    const char *const good[] = {"Terminal", "Disk Utility", "Über App 2.0", "a"};
    const char *const bad[] = {NULL, "", ".", "..", "../Terminal", "/tmp/x", "a/b", "a:b", "a\nb", ".hidden", "-rf", " x", "a\\b", "a\x7f", wide};
    for (size_t i = 0; i < sizeof good / sizeof *good; i++) assert(plain_name(good[i]));
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) assert(!plain_name(bad[i]));
    puts("name tests passed");
}

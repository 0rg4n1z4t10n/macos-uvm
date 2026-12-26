#pragma once
#include <stdbool.h>
#include <string.h>

/* What the inside of the VM may ask of the Mac in a remote session: a word from a fixed list, alone in a file. Nothing in it is used as a command, a path or an argument. */
enum { WISH_NONE = -1, WISH_REFUSED = -2, WISH_PICTURE = -3 };

/* The number of a start in NAMES, or one of the above. */
static int wish(const char *said, const char *const *names, int count) {
    size_t n = strlen(said);
    if (n && said[n - 1] == '\n') n--;
    if (!n) return WISH_NONE;
    if (n == 7 && !memcmp(said, "picture", 7)) return WISH_PICTURE;
    for (int i = 0; i < count; i++) if (n == strlen(names[i]) && !memcmp(said, names[i], n)) return i;
    return WISH_REFUSED;
}

/* At most MOST of a kind in a session, and GAP seconds from one to the next. */
typedef struct { double gap; int most; double last; int used; } allowance;
static bool may(allowance *a, double now) {
    if (a->used >= a->most || (a->used && now - a->last < a->gap)) return false;
    a->used++;
    a->last = now;
    return true;
}

/* After how many seconds a VM that ended by itself comes back, or less than 0 for not at all. RAN is how long it was there, QUICK counts those that ended within two minutes. */
static int comes_back_after(double ran, int *quick) {
    *quick = ran < 120 ? *quick + 1 : 0;
    return *quick > 6 ? -1 : *quick ? 5 << (*quick - 1) : 2;
}

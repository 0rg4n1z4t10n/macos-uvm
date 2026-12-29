/* The time in front of a log's lines, also hours after the click. */
#include "../src/stamp.h"
#include <stdio.h>
#include <string.h>

static int bad;
static void is(double since, const char *want) {
    char got[STAMP_LENGTH + 1];
    set_click(1.8e12);
    stamp(got, 1.8e12 + since);
    if (strcmp(got + 13, want) || strlen(got) != STAMP_LENGTH || !has_stamp(got)) bad++, printf("WRONG after %.0f ms: \"%s\"\n", since, got);
}

int main(void) {
    is(0, "+     0 ms | "), is(412, "+   412 ms | "), is(-30, "-    30 ms | "), is(999999, "+999999 ms | ");
    is(1000000, "+  1000 s  | "), is(12.5 * 3600e3, "+ 45000 s  | "), is(-7200e3, "-  7200 s  | ");
    printf("the times of a log: %d wrong\n", bad);
    return bad != 0;
}

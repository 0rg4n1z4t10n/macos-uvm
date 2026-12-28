/* What an experiment session does with a folder that is full, or was before it opened. */
#include "../src/lab-room.h"
#include <stdio.h>

#define GB (1ll << 30)
static int bad;
static void is(int got, int want, const char *what) { if (got != want) bad++, printf("WRONG %s: %d, not %d\n", what, got, want); }

int main(void) {
    lab_room r = {0};
    is(room_check(&r, 100 * GB, 128 * GB, 0), ROOM_FINE, "room at the start");
    is(room_check(&r, 128 * GB, 128 * GB, 5), ROOM_FINE, "just full");
    is(room_check(&r, 128 * GB + 1, 128 * GB, 10), ROOM_FULL, "a byte too much");
    r = (lab_room){0};
    is(room_check(&r, 131 * GB, 128 * GB, 0), ROOM_OPENS_FULL, "full before it opened");
    is(room_check(&r, 131 * GB + (1 << 20), 128 * GB, 5), ROOM_FINE, "a log line");
    is(room_check(&r, 130 * GB, 128 * GB, 10), ROOM_FINE, "a deletion");
    is(room_check(&r, 131 * GB, 128 * GB, 15), ROOM_FULL, "growth after a deletion");
    r = (lab_room){0};
    room_check(&r, 131 * GB, 128 * GB, 0);
    is(room_check(&r, 132 * GB, 128 * GB, 5), ROOM_FULL, "growth");
    r = (lab_room){0};
    room_check(&r, 131 * GB, 128 * GB, 100);
    is(room_check(&r, 131 * GB, 128 * GB, 699), ROOM_FINE, "time left");
    is(room_check(&r, 131 * GB, 128 * GB, 700), ROOM_FULL, "no time left");
    r = (lab_room){0};
    room_check(&r, 131 * GB, 128 * GB, 0);
    is(room_check(&r, 120 * GB, 128 * GB, 500), ROOM_FITS_AGAIN, "enough deleted");
    is(room_check(&r, 127 * GB, 128 * GB, 1000), ROOM_FINE, "the usual limit again");
    is(room_check(&r, 129 * GB, 128 * GB, 1005), ROOM_FULL, "the usual limit holds");
    is(room_is_short(115 * GB, 128 * GB), 0, "downloads below nine tenths");
    is(room_is_short(116 * GB, 128 * GB), 1, "no downloads above");
    printf("the folder of an experiment session: %d wrong\n", bad);
    return bad != 0;
}

/* What an experiment session does with a folder that is full, or was before it opened. */
#include "../src/lab-room.h"
#include <stdio.h>

#define GB (1ll << 30)
static int bad;
static void is(int got, int want, const char *what) { if (got != want) bad++, printf("WRONG %s: %d, not %d\n", what, got, want); }

int main(void) {
    lab_room r = {0};
    is(room_check(&r, 100 * GB, 256 * GB, 0), ROOM_FINE, "room at the start");
    is(room_check(&r, 256 * GB, 256 * GB, 5), ROOM_FINE, "just full");
    is(room_check(&r, 256 * GB + 1, 256 * GB, 10), ROOM_FULL, "a byte too much");
    r = (lab_room){0};
    is(room_check(&r, 259 * GB, 256 * GB, 0), ROOM_OPENS_FULL, "full before it opened");
    is(room_check(&r, 259 * GB + (1 << 20), 256 * GB, 5), ROOM_FINE, "a log line");
    is(room_check(&r, 258 * GB, 256 * GB, 10), ROOM_FINE, "a deletion");
    is(room_check(&r, 259 * GB, 256 * GB, 15), ROOM_FULL, "growth after a deletion");
    r = (lab_room){0};
    room_check(&r, 259 * GB, 256 * GB, 0);
    is(room_check(&r, 260 * GB, 256 * GB, 5), ROOM_FULL, "growth");
    r = (lab_room){0};
    room_check(&r, 259 * GB, 256 * GB, 100);
    is(room_check(&r, 259 * GB, 256 * GB, 699), ROOM_FINE, "time left");
    is(room_check(&r, 259 * GB, 256 * GB, 700), ROOM_FULL, "no time left");
    r = (lab_room){0};
    room_check(&r, 259 * GB, 256 * GB, 0);
    is(room_check(&r, 248 * GB, 256 * GB, 500), ROOM_FITS_AGAIN, "enough deleted");
    is(room_check(&r, 255 * GB, 256 * GB, 1000), ROOM_FINE, "the usual limit again");
    is(room_check(&r, 257 * GB, 256 * GB, 1005), ROOM_FULL, "the usual limit holds");
    is(room_is_short(230 * GB, 256 * GB), 0, "downloads below nine tenths");
    is(room_is_short(231 * GB, 256 * GB), 1, "no downloads above");
    long long next = 0;
    is(room_ends_programs(230 * GB, 256 * GB, &next), 0, "programs run below nine tenths");
    is(room_ends_programs(232 * GB, 256 * GB, &next), 1, "above they end");
    is(room_ends_programs(236 * GB, 256 * GB, &next), 0, "what begins then may delete");
    is(room_ends_programs(238 * GB, 256 * GB, &next), 1, "but not go on growing");
    is(room_ends_programs(200 * GB, 256 * GB, &next), 0, "room again");
    is(room_ends_programs(231 * GB, 256 * GB, &next), 1, "and full again");
    is(room_count_due(500 * GB, 0, 256 * GB, -1), 1, "the first count");
    is(room_count_due(500 * GB, 502 * GB, 256 * GB, 5), 0, "little has changed since");
    is(room_count_due(500 * GB, 503 * GB, 256 * GB, 5), 1, "3 GB were written");
    is(room_count_due(503 * GB, 500 * GB, 256 * GB, 5), 1, "3 GB were deleted");
    is(room_count_due(500 * GB, 500 * GB, 256 * GB, 60), 1, "a minute later");
    printf("the folder of an experiment session: %d wrong\n", bad);
    return bad != 0;
}

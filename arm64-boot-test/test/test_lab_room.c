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
    const long long keep = 16 * GB;
    lab_low l = {0};
    is(room_low(&l, 60 * GB, keep, 50 * GB, 50 * GB, 0), LOW_NO, "room on the disk");
    is(room_low(&l, 16 * GB, keep, 50 * GB, 50 * GB, 100), LOW_BEGINS, "the user's download took the room");
    is(room_low(&l, 12 * GB, keep, 50 * GB, 50 * GB, 105), LOW_GOES_ON, "what runs goes on");
    is(room_low(&l, 12 * GB, keep, 50 * GB + (1 << 20), 50 * GB, 110), LOW_GOES_ON, "a log line");
    is(room_low(&l, 12 * GB, keep, 51 * GB, 50 * GB, 115), LOW_GROWS, "but nothing may grow");
    is(room_low(&l, 12 * GB, keep, 40 * GB, 51 * GB, 120), LOW_GOES_ON, "a deletion");
    is(room_low(&l, 12 * GB, keep, 41 * GB, 40 * GB, 125), LOW_GROWS, "growth after a deletion");
    is(room_low(&l, 12 * GB, keep, 41 * GB, 41 * GB, 699), LOW_GOES_ON, "time left on a full disk");
    is(room_low(&l, 12 * GB, keep, 41 * GB, 41 * GB, 700), LOW_LATE, "no time left there");
    is(room_low(&l, 12 * GB, keep, 41 * GB, 41 * GB, 705), LOW_GOES_ON, "what begins then may delete");
    is(room_low(&l, 12 * GB, keep, 42 * GB, 41 * GB, 710), LOW_GROWS, "and not grow");
    is(room_low(&l, 20 * GB, keep, 30 * GB, 42 * GB, 720), LOW_OVER, "room again on the disk");
    is(room_low(&l, 20 * GB, keep, 30 * GB, 30 * GB, 725), LOW_NO, "as before");
    is(room_low(&l, 15 * GB, keep, 34 * GB, 30 * GB, 730), LOW_GROWS, "the session itself filled the disk");
    lab_memory m = {0};
    is(memory_check(&m, 64 * GB, 64 * GB, 0), MEMORY_FINE, "just all of the memory");
    is(memory_check(&m, 64 * GB + 1, 64 * GB, 1), MEMORY_ENDS_PROGRAMS, "a byte too much of it");
    is(memory_check(&m, 1 * GB, 64 * GB, 1.25), MEMORY_FINE, "they are gone");
    is(memory_check(&m, 65 * GB, 64 * GB, 60.9), MEMORY_ENDS_SESSION, "over it again right after");
    m = (lab_memory){0};
    is(memory_check(&m, 65 * GB, 64 * GB, 0), MEMORY_ENDS_PROGRAMS, "too much in the first look");
    is(memory_check(&m, 65 * GB, 64 * GB, 0.25), MEMORY_ENDS_SESSION, "ending them didn't help");
    m = (lab_memory){0};
    memory_check(&m, 65 * GB, 64 * GB, 100);
    is(memory_check(&m, 65 * GB, 64 * GB, 160), MEMORY_ENDS_PROGRAMS, "over it again much later");
    is(memory_check(&m, 65 * GB, 64 * GB, 219), MEMORY_ENDS_SESSION, "and right after that");
    printf("the folder and the memory of an experiment session: %d wrong\n", bad);
    return bad != 0;
}

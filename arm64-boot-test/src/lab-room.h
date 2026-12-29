#pragma once

/* How much an experiment session's folder may hold. A session may open over its limit, or nobody but the Mac's user could ever make room: then nothing may grow, each deletion lowers what is
 * allowed, and what is still over the limit after ten minutes ends the session as any full folder does. */
typedef struct { long long allowed; double until; } lab_room;
enum { ROOM_FINE, ROOM_OPENS_FULL, ROOM_FITS_AGAIN, ROOM_FULL };
#define ROOM_LOGS (16ll << 20) /* what the commands that delete may print meanwhile */
#define ROOM_SECONDS 600

/* From nine tenths on no new download may begin. */
static inline int room_is_short(long long size, long long most) { return size > most / 10 * 9; }

/* There, whether what runs has to end: once, and again whenever a fiftieth of the limit has come on top. In between, commands can delete. */
static inline int room_ends_programs(long long size, long long most, long long *next) {
    if (!room_is_short(size, most)) *next = 0;
    else if (size > *next) return *next = size + most / 50, 1;
    return 0;
}

static inline int room_check(lab_room *r, long long size, long long most, double seconds) {
    if (!r->allowed) {
        r->allowed = size > most ? size + ROOM_LOGS : most;
        r->until = size > most ? seconds + ROOM_SECONDS : 0;
        return size > most ? ROOM_OPENS_FULL : ROOM_FINE;
    }
    if (r->until && size <= most) {
        *r = (lab_room){most, 0};
        return ROOM_FITS_AGAIN;
    }
    if (size > r->allowed || (r->until && seconds >= r->until)) return ROOM_FULL;
    if (r->until && size + ROOM_LOGS < r->allowed) r->allowed = size + ROOM_LOGS;
    return ROOM_FINE;
}

/* Whether to count the folder again: the disk's free space has changed by a hundredth of the limit since the last count, or a minute has passed. */
static inline int room_count_due(long long free_now, long long free_then, long long most, double since) {
    long long by = free_now > free_then ? free_now - free_then : free_then - free_now;
    return since < 0 || since >= 60 || by > most / 100;
}

/* The Mac's disk has less than KEEP free, or nearly: the user may be downloading. The session gets ROOM_SECONDS to delete files of its own. Whatever makes its folder grow meanwhile ends at once, and
 * after that time all that runs in it, but the session stays open for deletions. */
typedef struct { int is, late; double since; long long size; } lab_low;
enum { LOW_NO, LOW_BEGINS, LOW_GOES_ON, LOW_GROWS, LOW_LATE, LOW_OVER };
#define LOW_NEARLY (256ll << 20)

/* SIZE_THEN is what the folder held at the last count, or -1. */
static inline int room_low(lab_low *l, long long free_now, long long keep, long long size, long long size_then, double seconds) {
    if (free_now >= keep + LOW_NEARLY) {
        int was = l->is;
        *l = (lab_low){0};
        return was ? LOW_OVER : LOW_NO;
    }
    if (!l->is) {
        *l = (lab_low){1, 0, seconds, size};
        return size_then >= 0 && size > size_then + ROOM_LOGS ? LOW_GROWS : LOW_BEGINS;
    }
    if (size > l->size + ROOM_LOGS) return l->size = size, LOW_GROWS;
    if (size < l->size) l->size = size;
    if (!l->late && seconds >= l->since + ROOM_SECONDS) return l->late = 1, LOW_LATE;
    return LOW_GOES_ON;
}

/* The session's programs use more memory together than MOST: they end, and the session stays. If they are over it again within MEMORY_SECONDS, which they also are when ending them didn't help, the session ends too. */
typedef struct { int ended; double at; } lab_memory;
enum { MEMORY_FINE, MEMORY_ENDS_PROGRAMS, MEMORY_ENDS_SESSION };
#define MEMORY_SECONDS 60

static inline int memory_check(lab_memory *m, long long used, long long most, double seconds) {
    if (used <= most) return MEMORY_FINE;
    if (m->ended && seconds < m->at + MEMORY_SECONDS) return MEMORY_ENDS_SESSION;
    *m = (lab_memory){1, seconds};
    return MEMORY_ENDS_PROGRAMS;
}

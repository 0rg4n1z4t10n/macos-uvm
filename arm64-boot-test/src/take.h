/* When the translated sandbox rules of a start are taken for later VMs. Only what macOS wrote before anybody clicked or typed may be taken, and a person may do that at any moment. So they are taken as soon
 * as the first picture is there, again a little later for those of slower services, and at every start, since only rules that no earlier start left are written at all. */
#pragma once
#include <stdbool.h>

#define TAKE_TOUCHED 3
#define TAKE_NOTHING 4
/* DIR holds a file for each new rule. TOUCHED is there from the first click or key on. */
#define TAKE_RULES(DIR, TOUCHED) "test ! -e " TOUCHED " || exit 3; ls " DIR "/[0-9a-f]* > /dev/null 2>&1 || exit 4; cat " DIR "/[0-9a-f]* || exit 1; test ! -e " TOUCHED " || exit 3"

static const unsigned take_waits[] = {0, 1, 3};

/* TAKE answers 0 for new ones, TAKE_TOUCHED, TAKE_NOTHING, or -1 when the VM is gone. IN_FULL: goes on though there was nothing new. Returns how often something new was there. */
static inline int take_in_turns(int (*take)(void *), void *with, bool in_full, unsigned (*wait)(unsigned)) {
    int got = 0;
    for (unsigned i = 0; i < sizeof take_waits / sizeof *take_waits; i++) {
        if (i) wait(take_waits[i]);
        int n = take(with);
        got += !n;
        if ((n && n != TAKE_NOTHING) || (n && !in_full && !got)) break;
    }
    return got;
}

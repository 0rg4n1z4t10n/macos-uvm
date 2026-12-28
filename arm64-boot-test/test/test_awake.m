/* Whether a session keeps the Mac awake and lets go of it, by what pmset says. */
#import <Foundation/Foundation.h>
#include "../src/awake.h"
#include <unistd.h>

static bool held(const char *what) {
    char line[200];
    snprintf(line, sizeof line, "pmset -g assertions | grep -q 'caffeinate.*%s'", what);
    return !system(line);
}

int main(void) {
    int bad = 0;
#define CHECK(what, is) (is) ? printf("ok: %s\n", what) : (bad++, printf("NOT ok: %s\n", what))
    keep_awake(true, false), sleep(1);
    CHECK("the Mac stays awake", held("PreventUserIdleSystemSleep"));
    CHECK("its display may go dark", !held("PreventUserIdleDisplaySleep"));
    keep_awake(false, false), usleep(300000);
    CHECK("it lets go of that", !held("PreventUserIdleSystemSleep"));
    keep_awake(true, true), sleep(1);
    CHECK("with windows the display stays on", held("PreventUserIdleDisplaySleep"));
    keep_awake(false, true), usleep(300000);
    CHECK("it lets go of that too", !held("PreventUserIdle"));
    return bad;
}

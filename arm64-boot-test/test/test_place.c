/* Cases P2 to P4 of docs/apple-silicon/window-tests.md: the pointer's place, without a Mac. */
#include <assert.h>
#include <math.h>
#include <stdio.h>

typedef struct { double x, y; } CGPoint;
typedef struct { double width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
static CGPoint CGPointMake(double x, double y) { return (CGPoint){x, y}; }
#include "../window/place.h"

#define HOST_HEIGHT 1329.0

/* A window at AT in the guest, shown at SHOWN on the Mac (both counted from the top): each point inside has to lead to the same point inside. */
static void check(CGRect at, CGPoint shown) {
    CGRect frame = {{shown.x, HOST_HEIGHT - shown.y - at.size.height}, at.size};
    for (int i = 0; i <= 4; i++)
        for (int k = 0; k <= 4; k++) {
            double x = at.size.width * i / 4, y = at.size.height * k / 4;
            CGPoint g = place_in_guest((CGPoint){shown.x + x, HOST_HEIGHT - shown.y - y}, frame, at);
            assert(fabs(g.x - at.origin.x - x) < 0.01 && fabs(g.y - at.origin.y - y) < 0.01);
        }
}

int main(void) {
    check((CGRect){{40, 30}, {860, 499}}, (CGPoint){40, 40});       /* P2: pushed down by the Mac's menu bar */
    check((CGRect){{487, 357}, {1082, 667}}, (CGPoint){487, 357});  /* P3 */
    check((CGRect){{300, 200}, {860, 499}}, (CGPoint){-1200, 90});  /* P4: moved to a display on the left */
    check((CGRect){{0, 30}, {2056, 1299}}, (CGPoint){0, 40});       /* P4: zoomed */
    puts("pointer tests passed");
}

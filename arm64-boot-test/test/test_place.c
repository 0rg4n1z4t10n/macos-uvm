/* Cases P2 to P4 of docs/apple-silicon/window-tests.md: the pointer's place, without a Mac. */
#include <assert.h>
#include <math.h>
#include <stdio.h>

typedef struct { double x, y; } CGPoint;
typedef struct { double width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
static CGPoint CGPointMake(double x, double y) { return (CGPoint){x, y}; }
static CGRect CGRectMake(double x, double y, double w, double h) { return (CGRect){{x, y}, {w, h}}; }
#include "../window/place.h"

#define HOST_HEIGHT 1117.0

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
    check((CGRect){{400, 300}, {1000, 600}}, (CGPoint){400, 300});  /* P3 */
    check((CGRect){{300, 200}, {860, 499}}, (CGPoint){-1200, 90});  /* P4: moved to a display on the left */
    check((CGRect){{0, 30}, {1728, 1087}}, (CGPoint){0, 40});       /* P4: zoomed */
    CGRect small = centered((CGRect){{0, 0}, {1728, 1117}}, (CGSize){585, 366}), large = centered((CGRect){{0, 0}, {1728, 1117}}, (CGSize){2000, 500});
    assert(small.origin.x == 571 && small.origin.y == 375 && small.size.width == 585 && small.size.height == 366);
    assert(large.origin.x == 0 && large.origin.y == 308 && large.size.width == 1728 && large.size.height == 500);
    CGPoint half = place_in_guest((CGPoint){150, 1000}, (CGRect){{100, 900}, {200, 200}}, (CGRect){{10, 20}, {400, 100}}); /* two sizes */
    assert(fabs(half.x - 110) < 0.01 && fabs(half.y - 70) < 0.01);
    puts("pointer tests passed");
}

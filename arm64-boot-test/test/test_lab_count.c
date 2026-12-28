/* test_lab_count.c: count_once on made-up pieces. Runs anywhere. */
#include "../src/lab-count.h"
#include <stdio.h>
static int bad;
static void is(long long got, long long want, const char *what) { if (got != want) bad++; printf("%s: %s, %lld\n", got == want ? "right" : "WRONG", what, got); }
#define SUM(...) count_once((count_piece[]){__VA_ARGS__}, sizeof (count_piece[]){__VA_ARGS__} / sizeof(count_piece))
int main(void) {
    is(count_once((count_piece[1]){{0, 0}}, 0), 0, "nothing");
    is(SUM({100, 50}, {200, 50}), 100, "two pieces");
    is(SUM({200, 50}, {100, 50}, {200, 50}), 100, "one of them in two files");
    is(SUM({100, 100}, {100, 40}, {140, 20}, {300, 40}), 140, "a copy of which 40 were changed");
    is(SUM({100, 100}, {150, 100}), 150, "two that overlap");
    is(SUM({0, 10}, {5, 2}, {8, 4}), 12, "one within another");
    printf("the count of a folder: %d wrong\n", bad);
    return bad != 0;
}

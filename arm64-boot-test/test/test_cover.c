/* Case W5 of docs/apple-silicon/window-tests.md: of a window behind others, exactly the points that show are taken from the screen. */
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include "../window/cover.h"

enum { W = 64, H = 48 };

static box any(void) {
    box b = {rand() % W - 8, rand() % H - 8, 0, 0};
    b.x1 = b.x0 + 1 + rand() % 30, b.y1 = b.y0 + 1 + rand() % 24;
    return b;
}

static bool in(box b, int x, int y) { return x >= b.x0 && x < b.x1 && y >= b.y0 && y < b.y1; }

static void test_stretch(void) {
    const uint32_t from[] = {1, 2, 3, 4, 5, 6};
    uint32_t to[24], same[6];
    stretch(from, 3, 2, to, 6, 4);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 6; x++) assert(to[y * 6 + x] == from[y / 2 * 3 + x / 2]);
    stretch(from, 3, 2, same, 3, 2);
    assert(!memcmp(from, same, sizeof from));
}

int main(void) {
    test_stretch();
    static uint32_t screen[H][W + 3];
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) screen[y][x] = (uint32_t)(y * 1000 + x + 1);
    for (int round = 0; round < 20000; round++) {
        box w = any(), front[6], out[64];
        int n = rand() % 7;
        for (int i = 0; i < n; i++) front[i] = any();
        int k = left_of(w, front, n, out, 64), wide = w.x1 - w.x0, high = w.y1 - w.y0;
        assert(k >= 0);
        uint32_t *own = calloc((size_t)(wide * high), 4);
        for (int i = 0; i < k; i++) copy_box((const uint8_t *)screen, sizeof screen[0], W, H, w, out[i], own);
        for (int y = w.y0; y < w.y1; y++)
            for (int x = w.x0; x < w.x1; x++) {
                bool covered = x < 0 || y < 0 || x >= W || y >= H;
                int times = 0;
                for (int i = 0; i < n; i++) covered |= in(front[i], x, y);
                for (int i = 0; i < k; i++) times += in(out[i], x, y);
                assert(own[(y - w.y0) * wide + x - w.x0] == (covered ? 0 : (uint32_t)(y * 1000 + x + 1)));
                assert(times <= 1);
            }
        free(own);
    }
    box w = {0, 0, 10, 10}, out[2];
    assert(left_of(w, (box[]){{4, 4, 6, 6}}, 1, out, 2) == -1);
    puts("overlap tests passed");
}

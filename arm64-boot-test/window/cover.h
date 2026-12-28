#pragma once
#include <stdint.h>
#include <string.h>

typedef struct { int x0, y0, x1, y1; } box; /* x1 and y1 are outside */

static inline bool boxes_meet(box a, box b) { return a.x0 < b.x1 && b.x0 < a.x1 && a.y0 < b.y1 && b.y0 < a.y1; }

/* What is left of W behind the N boxes of FRONT, as boxes in OUT. -1 if there are more than ROOM. */
static inline int left_of(box w, const box *front, int n, box *out, int room) {
    int have = 1;
    if (room < 1) return -1;
    out[0] = w;
    for (int i = 0; i < n; i++) {
        box f = front[i];
        for (int k = 0, old = have; k < old;) {
            box p = out[k];
            if (!boxes_meet(p, f)) { k++; continue; }
            box part[4] = {{p.x0, p.y0, p.x1, f.y0}, {p.x0, f.y1, p.x1, p.y1}, {p.x0, p.y0 > f.y0 ? p.y0 : f.y0, f.x0, p.y1 < f.y1 ? p.y1 : f.y1}, {f.x1, p.y0 > f.y0 ? p.y0 : f.y0, p.x1, p.y1 < f.y1 ? p.y1 : f.y1}};
            out[k] = out[--old];
            out[old] = out[--have];
            for (int j = 0; j < 4; j++) {
                if (part[j].x0 >= part[j].x1 || part[j].y0 >= part[j].y1) continue;
                if (have == room) return -1;
                out[have++] = part[j];
            }
        }
    }
    return have;
}

/* Copies box B of the screen into TO, a picture of window W alone. Both have 4 bytes for each point. */
static inline void copy_box(const uint8_t *screen, size_t row, int width, int height, box w, box b, uint32_t *to) {
    if (b.x0 < 0) b.x0 = 0;
    if (b.y0 < 0) b.y0 = 0;
    if (b.x1 > width) b.x1 = width;
    if (b.y1 > height) b.y1 = height;
    if (b.x0 >= b.x1) return;
    for (int y = b.y0; y < b.y1; y++)
        memcpy(to + (size_t)(y - w.y0) * (size_t)(w.x1 - w.x0) + (b.x0 - w.x0), screen + (size_t)y * row + (size_t)b.x0 * 4, (size_t)(b.x1 - b.x0) * 4);
}

/* A picture at another size, from the nearest points. */
static inline void stretch(const uint32_t *from, size_t fx, size_t fy, uint32_t *to, size_t x, size_t y) {
    for (size_t b = 0; b < y; b++)
        for (size_t a = 0; a < x; a++) to[b * x + a] = from[b * fy / y * fx + a * fx / x];
}

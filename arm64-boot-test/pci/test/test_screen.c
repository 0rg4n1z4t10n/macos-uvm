/* The plain screen as Apple's driver uses it: found on the bus, sized, switched on, described, set to its size, drawn on. */
#include "../screen.h"
#include "check.h"
#include <string.h>

#define SPACE 0x40000000ull
#define AT (SPACE + (SCREEN_SLOT << 15))

static struct { uint8_t *memory; uint64_t pa, len; bool there, writable; int calls; } seen;
static void map(void *memory, uint64_t pa, uint64_t len, bool there, bool writable) { seen = (typeof(seen)){memory, pa, len, there, writable, seen.calls + 1}; }

static uint64_t rd(uint64_t pa, unsigned size) { uint64_t v = ~0ull; CHECK(screen_access(pa, size, false, &v)); return v; }
static void wr(uint64_t pa, unsigned size, uint64_t v) { CHECK(screen_access(pa, size, true, &v)); }

int main(void) {
    const uint64_t bus = 0x200000000, picture = 0xa4000000, control = 0xa0100000;
    screen_config c = {.width = 1728, .height = 1117, .per_inch = 110, .ecam = SPACE, .bus = bus, .map = map};
    uint64_t v = 0;
    screen_view s;
    CHECK(!screen_access(AT, 4, false, &v) && !screen_touched(bus + picture) && !screen_news(&s));
    CHECK(!screen_start(&c) && screen_start(&c));
    CHECK(!screen_access(SPACE + (1 << 15), 4, false, &v) && !screen_access(control, 4, false, &v));

    CHECK(rd(AT, 4) == 0x11111234 && rd(AT + 0x2c, 2) == 0x1af4 && rd(AT + 0x2e, 2) == 0x1100 && rd(AT + 0xb, 1) == 3 && rd(AT + 0xe, 1) == 0);
    wr(AT, 4, 0), wr(AT + 0x2c, 4, 0);
    CHECK(rd(AT, 4) == 0x11111234 && rd(AT + 0x2c, 4) == 0x11001af4 && rd(AT + 0x100, 4) == 0);
    for (int i = 0; i < 6; i++) wr(AT + 0x10 + 4 * i, 4, ~0u);
    CHECK(rd(AT + 0x10, 4) == 0xff000000 && rd(AT + 0x18, 4) == 0xfffff000 && !rd(AT + 0x14, 4) && !rd(AT + 0x1c, 4) && !seen.calls);
    wr(AT + 0x10, 4, picture), wr(AT + 0x18, 4, control), wr(AT + 4, 2, 6);
    CHECK(seen.calls == 1 && seen.there && seen.writable && seen.pa == bus + picture && seen.len == 16 << 20);

    uint8_t d[128], sum = 0;
    for (unsigned i = 0; i < 128; i++) d[i] = (uint8_t)rd(control + i, 1), sum += d[i];
    CHECK(!sum && !d[0] && d[1] == 0xff && d[6] == 0xff && !d[7]);
    CHECK((d[0x3a] >> 4 << 8 | d[0x38]) == 1728 && (d[0x3d] >> 4 << 8 | d[0x3b]) == 1117 && (d[0x36] | d[0x37] << 8));
    CHECK(rd(control + 0x500, 2) == 0xb0c5 && rd(control + 0x514, 2) == 256);

    CHECK(!screen_news(&s));
    wr(control + 0x400, 1, 0x20);
    const uint16_t set[][2] = {{4, 0}, {5, 0}, {1, 1728}, {2, 1117}, {3, 32}, {6, 1728}, {7, 1117}, {8, 0}, {9, 0}, {4, 0x41}};
    for (unsigned i = 0; i < sizeof set / sizeof *set; i++) wr(control + 0x500 + 2 * set[i][0], 2, set[i][1]);
    CHECK(rd(control + 0x502, 2) == 1728 && rd(control + 0x504, 2) == 1117);

    CHECK(screen_news(&s) && s.width == 1728 && s.height == 1117 && s.stride == 1728 * 4 && s.pixels == seen.memory);
    CHECK(seen.there && !seen.writable && !screen_news(&s));
    CHECK(!screen_touched(picture) && !screen_touched(bus + control) && screen_touched(bus + picture + 5000) && seen.writable);
    int calls = seen.calls;
    CHECK(screen_touched(bus + picture + (16 << 20) - 1) && seen.calls == calls && !screen_touched(bus + picture + (16 << 20)));
    CHECK(screen_news(&s) && !screen_news(&s));

    wr(control + 0x512, 2, 3000);
    CHECK(!screen_news(&s));
    wr(control + 0x512, 2, 0);
    CHECK(screen_news(&s));
    wr(AT + 0x10, 4, 0xa8000000);
    CHECK(seen.there && seen.writable && seen.pa == bus + 0xa8000000);
    wr(AT + 4, 2, 0);
    CHECK(!seen.there && seen.pa == bus + 0xa8000000 && !screen_touched(bus + 0xa8000000) && !screen_access(control, 4, false, &v));

    unsigned seed = 1;
    for (int i = 0; i < 2000000; i++) {
        uint64_t at = (rand_r(&seed) & 1 ? AT : control) + (unsigned)rand_r(&seed) % 0x1100, value = (uint64_t)rand_r(&seed) << 20 ^ (uint64_t)rand_r(&seed);
        screen_access(at, 1u << (rand_r(&seed) & 3), rand_r(&seed) & 1, &value);
        if (!(i & 15) && screen_news(&s)) CHECK(s.pixels >= seen.memory && s.pixels + (uint64_t)s.stride * (uint64_t)s.height <= seen.memory + (16 << 20));
        if (!(i & 31)) wr(AT + 0x18, 4, control), wr(AT + 0x10, 4, picture), wr(AT + 4, 2, 6);
    }
    printf("all screen tests passed\n");
    return 0;
}

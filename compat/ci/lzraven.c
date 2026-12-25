/* lzraven.c: unpacks LZRAVEN, the format of macOS 27's updates ("pbzm" streams). Apple's own unpacker is only in macOS 27's libcompression.
 *
 * Written after the format description and the reference decoder of liblzraven by anat0m1a (https://github.com/anat0m1a/liblzraven, commit 700b88c, 0BSD),
 * whose tables, model layout and order of reads this follows. Every length, distance and place comes from the input and is checked before it is used.
 *
 *   cc -O3 -shared -fPIC -o liblzraven.so lzraven.c     long lzraven(dst, room, src, size): bytes written, or one of the errors below */
#include <stddef.h>
#include <stdint.h>
#include <string.h>

enum { BAD_HEADER = -1, CUT_SHORT = -2, NO_ROOM = -3, BAD_BLOCK = -4, BAD_DISTANCE = -5 };
enum { BLOCK = 512 << 10, TAIL = 32, ONE = 16384, LITERAL = 16, STATES = 14 };

typedef int16_t lanes __attribute__((vector_size(32)));
typedef union { uint16_t v[16]; lanes all; } cdf;

typedef struct {
    uint16_t is_command[STATES][4];
    cdf command[STATES];
    cdf near_high[3][4][16], near_low[3][16];
    cdf high[4][4], low[4][4][16];
    cdf short_repeat[4];
    struct ladder { cdf first[7][4], second[4], ten, fourteen; } repeat, match;
    cdf distance[7][2];
    uint32_t last[4], size;
    unsigned state;
} model;

typedef struct {
    uint64_t state[8];
    const uint8_t *at, *end;
    unsigned next;
    int empty;
} coder;

static const uint8_t after_literal[STATES] = {0, 0, 0, 2, 3, 1, 5, 1, 7, 4, 6, 8, 6, 8};
static const uint8_t since_match[STATES] = {4, 3, 3, 2, 1, 2, 1, 2, 1, 0, 0, 0, 0, 0};

static uint32_t get32(const uint8_t *p) {
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static void put32(uint8_t *p, uint32_t v) {
    for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> 8 * i);
}

static inline uint64_t *filled(coder *c, unsigned i) {
    uint64_t *s = &c->state[i & 7];
    if (*s >> 32) return s;
    if (c->end - c->at < 4) {
        c->empty = 1;
        return s;
    }
    *s = *s << 32 | get32(c->at);
    c->at += 4;
    return s;
}

static inline uint32_t bits_of(coder *c, unsigned i, unsigned n) {
    uint64_t *s = filled(c, i);
    uint32_t v = (uint32_t)(*s & (((uint64_t)1 << n) - 1));
    *s >>= n;
    return v;
}

static inline uint32_t bits(coder *c, unsigned n) { return bits_of(c, c->next++, n); }

static inline unsigned flag(coder *c, uint16_t *p) {
    uint64_t *s = filled(c, c->next++);
    uint32_t x = *s & (ONE - 1), zero = *p;
    if (x < zero) {
        *p += (ONE - zero) >> 5;
        *s = zero * (*s >> 14) + x;
        return 0;
    }
    *p -= zero >> 5;
    *s = (ONE - zero) * (*s >> 14) + x - zero;
    return 1;
}

static inline __attribute__((always_inline)) unsigned nibble(coder *c, cdf *p, int rate) {
    static const cdf up = {{32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 480, 512}};
    uint64_t *s = filled(c, c->next++);
    uint32_t x = *s & (ONE - 1);
    lanes above = p->all > (int16_t)x, target = up.all + (above & (int16_t)(ONE - 512 + (1 << rate) - 1));
    int count = 0;
    for (int i = 0; i < 16; i++) count += above[i];
    unsigned symbol = (unsigned)(16 + count) & 15;
    uint32_t below = symbol ? p->v[symbol - 1] : 0;
    *s = (uint64_t)(p->v[symbol] - below) * (*s >> 14) + x - below;
    p->all += (target - p->all) >> rate;
    return symbol;
}

static unsigned length_of(coder *c, struct ladder *l, unsigned kind, unsigned place) {
    unsigned a = nibble(c, &l->first[kind][place], 6);
    if (a <= 9) return a;
    if (a == 15) return 330;
    if (a == 10) return 10 + nibble(c, &l->ten, 6);
    if (a == 14) a += nibble(c, &l->fourteen, 6);
    return 16 * a - 150 + nibble(c, &l->second[place], 6);
}

static void start(model *m) {
    cdf *p = m->command, *end = (cdf *)m->last;
    memset(m, 0, sizeof *m);
    for (int s = 0; s < STATES; s++)
        for (int i = 0; i < 4; i++) m->is_command[s][i] = ONE / 2;
    for (; p < end; p++)
        for (int i = 0; i < 16; i++) p->v[i] = (uint16_t)(ONE / 16 * (i + 1));
    for (int s = 0; s < STATES; s++)
        for (int i = 0, sum = 0; i < 16; i++) {
            sum += i == 0 || (s <= 8 ? i == 7 || i == 8 : i <= 2) ? 17 : 1;
            m->command[s].v[i] = (uint16_t)(sum * 256);
        }
    for (int i = 0; i < 4; i++) m->last[i] = 1;
}

static int seed(coder *c, const uint8_t *src, size_t size) {
    if (size < 8) return 0;
    *c = (coder){.at = src + 8, .end = src + size};
    c->state[0] = (uint64_t)get32(src) << 32 | get32(src + 4);
    for (int i = 1; i < 8; i++) {
        uint64_t low = bits_of(c, 0, 32);
        unsigned n = bits_of(c, 0, 5);
        uint64_t high = ((uint64_t)1 << n) + bits_of(c, 0, n);
        c->state[i] = high << 32 | low;
    }
    return !c->empty;
}

static void copy(uint8_t *to, size_t distance, size_t length) {
    const uint8_t *from = to - distance;
    if (distance >= length) memcpy(to, from, length);
    else if (distance == 1) memset(to, *from, length);
    else for (size_t i = 0; i < length; i++) to[i] = from[i];
}

static long block(model *m, const uint8_t *src, size_t packed, uint8_t *dst, size_t at, size_t room) {
    coder c;
    if (!seed(&c, src, packed)) return BAD_BLOCK;
    unsigned n = bits_of(&c, 0, 5);
    uint32_t change = n ? (uint32_t)(bits_of(&c, 1, n) + ((uint64_t)1 << n) - 1) : 0;
    c.next = n ? 2 : 1;
    m->size += (change >> 1) ^ (0 - (change & 1));
    if (c.empty || m->size < 2 * TAIL || m->size > BLOCK) return BAD_BLOCK;
    if (m->size > room - at) return NO_ROOM;

    size_t pos = at, end = at + m->size - TAIL;
    if (!pos) dst[pos++] = (uint8_t)bits(&c, 8);
    while (pos < end) {
        unsigned place = pos & 3, state = m->state;
        if (c.empty) return BAD_BLOCK;
        if (flag(&c, &m->is_command[state][place])) {
            unsigned top = dst[pos - 1] >> 6, since = since_match[state], high, low;
            if (since <= 2) {
                if (m->last[0] > pos) return BAD_DISTANCE;
                unsigned like = dst[pos - m->last[0]];
                high = nibble(&c, &m->near_high[since][top][like >> 4], 6);
                low = high == like >> 4 ? nibble(&c, &m->near_low[since][like & 15], 6) : nibble(&c, &m->low[place][top][high], 7);
            } else {
                high = nibble(&c, &m->high[place][top], 7);
                low = nibble(&c, &m->low[place][top][high], 7);
            }
            dst[pos++] = (uint8_t)(high << 4 | low);
            m->state = after_literal[state];
            continue;
        }
        unsigned command = nibble(&c, &m->command[state], 6), back = 0;
        uint64_t distance;
        size_t length;
        if (command <= 6) {
            length = 2 + length_of(&c, &m->match, command, place);
            unsigned a = nibble(&c, &m->distance[command][0], 7), b = nibble(&c, &m->distance[command][1], 7);
            if (command) {
                unsigned width = (a >> 2) + 4 * command;
                distance = ((uint64_t)(4 | (a & 3)) << (width + 2)) + ((uint64_t)bits(&c, width - 2) << 4) + b + 1;
            } else {
                distance = (a << 4) + b + 1;
            }
            back = 3;
        } else {
            if (command > 7) back = command & 3;
            distance = m->last[back];
            length = command == 7 ? 1 : command <= 11 ? 2 + nibble(&c, &m->short_repeat[place], 6) : 18 + length_of(&c, &m->repeat, 0, place);
        }
        if (distance > pos) return BAD_DISTANCE;
        if (length > end - pos) return BAD_BLOCK;
        for (; back; back--) m->last[back] = m->last[back - 1];
        m->last[0] = (uint32_t)distance;
        copy(dst + pos, distance, length);
        pos += length;
        m->state = command <= 6 ? (state <= 8 ? 11 : 13) : state > 8 ? 12 : command == 7 ? 9 : 10;
    }
    for (int i = 0; i < 8; i++) {
        if (c.state[i] >> 32 != 1) return BAD_BLOCK;
        put32(dst + end + 4 * i, (uint32_t)c.state[i]);
    }
    return c.empty || c.end - c.at >= 4 ? BAD_BLOCK : (long)m->size;
}

/* The packer turned the relative targets of bl and adrp into places in the whole output. */
static void arm64(uint8_t *dst, size_t at, size_t end, unsigned phase) {
    for (at += phase; at + 4 <= end; at += 4) {
        uint32_t w = get32(dst + at);
        if (w >> 26 == 0x25 && !((w + 0x800000) & 0x3000000)) {
            uint32_t to = (w - (uint32_t)(at >> 2)) & 0xffffff;
            put32(dst + at, 0x94000000 | (to >> 23) * 0x3000000 | to);
        } else if ((w & 0x9f000000) == 0x90000000 && !((w + 0x400000) & 0x800000)) {
            uint32_t to = (((w >> 29 & 3) << 18 | (w >> 5 & 0x3ffff)) - (uint32_t)(at >> 12)) & 0xfffff;
            put32(dst + at, (w & 0x9000001f) | (to & 3) << 29 | (to >> 2 | (to >> 19) << 18) << 5);
        }
    }
}

/* The same for x86's call and jmp. */
static void x86(uint8_t *dst, size_t at, size_t end) {
    while (at + 5 <= end) {
        uint8_t *p = dst + at;
        if ((p[0] & 0xfe) != 0xe8) {
            at++;
        } else if (p[4] != 0 && p[4] != 0xff) {
            at += 4;
        } else {
            uint32_t to = ((uint32_t)(p[4] & 1) << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]) - (uint32_t)(at + 1);
            put32(p + 1, (to & 0x1ffffff) | (to >> 24 & 1) * 0xfe000000);
            at += 5;
        }
    }
}

long lzraven(uint8_t *dst, size_t room, const uint8_t *src, size_t size) {
    size_t at = 8, out = 0;
    model m;
    if (size < 12) return CUT_SHORT;
    if (get32(src) != 0xecca002b || get32(src + 4) & 0x3ffffff) return BAD_HEADER;
    start(&m);
    for (;;) {
        if (size - at < 4) return CUT_SHORT;
        uint32_t head = get32(src + at), packed = head >> 12;
        if (!packed) break;
        at += 4;
        if (packed > size - at) return CUT_SHORT;
        if (out % BLOCK) return BAD_BLOCK;
        long n = packed;
        if (!(head & 1)) n = block(&m, src + at, packed, dst, out, room);
        else if (packed > BLOCK) return BAD_BLOCK;
        else if (packed > room - out) return NO_ROOM;
        else memcpy(dst + out, src + at, packed);
        if (n < 0) return n;
        out += (size_t)n;
        at += packed;
    }
    /* Only now, since matches reach back into bytes as the packer saw them. */
    size_t from = 0;
    for (at = 8; from < out; from += BLOCK) {
        uint32_t head = get32(src + at);
        size_t end = out - from < BLOCK ? out : from + BLOCK;
        at += 4 + (head >> 12);
        if (end - from < 64) break;
        if (head & 4) x86(dst, from, end);
        if (head & 2) arm64(dst, from, end, head >> 10 & 3);
    }
    return (long)out;
}

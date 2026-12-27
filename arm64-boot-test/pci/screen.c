#include "screen.h"
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

enum { WIDTH = 1, HEIGHT, DEPTH, ENABLE, BANK, LINE_WIDTH, LINES, LEFT, TOP, MEMORY, REGISTERS };
#define SCREEN_KIND 0xb0c5
#define REGISTERS_AT 0x500
#define CONTROL_SIZE 0x1000u

static screen_config C;
static uint8_t cfg[256], writable[256], description[128];
static uint16_t regs[REGISTERS + 1];
static uint8_t *picture;
static uint64_t picture_size, mapped_at;
static bool dirty;
static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER;

static int notes; /* so many are left, with UVM_PCI_LOG as in pci.h */

static void note(const char *how, ...) {
    va_list l;
    if (notes <= 0) return;
    notes--;
    char line[160];
    va_start(l, how);
    vsnprintf(line, sizeof line, how, l);
    va_end(l);
    fprintf(stderr, "pci: %d: %s\n", SCREEN_SLOT, line);
}

static uint32_t get32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static void put32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }

/* The screen's description of itself, by VESA's E-EDID standard 1.4: one timing, the size that was asked for. */
static void describe(uint8_t d[128], int w, int h, int per_inch) {
    static const uint8_t head[] = {0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0};
    int across = w * 254 / (per_inch * 10), down = h * 254 / (per_inch * 10), blank_w = 160, blank_h = 35;
    uint32_t clock = (uint32_t)((uint64_t)(w + blank_w) * (uint64_t)(h + blank_h) * 60 / 10000);
    if (clock > 0xffff) clock = 0xffff;
    memset(d, 0, 128);
    memcpy(d, head, 8);
    d[8] = ('U' - 64) << 2 | ('V' - 64) >> 3, d[9] = (uint8_t)(('V' - 64) << 5 | ('M' - 64));
    d[10] = 1, d[16] = 1, d[17] = 2020 - 1990, d[18] = 1, d[19] = 4;
    d[20] = 0xa5, d[21] = (uint8_t)(across / 10), d[22] = (uint8_t)(down / 10), d[23] = 120, d[24] = 0x06;
    static const uint8_t srgb[] = {0xee, 0x91, 0xa3, 0x54, 0x4c, 0x99, 0x26, 0x0f, 0x50, 0x54};
    memcpy(d + 25, srgb, sizeof srgb);
    memset(d + 38, 1, 16);
    uint8_t *t = d + 54;
    t[0] = (uint8_t)clock, t[1] = (uint8_t)(clock >> 8);
    t[2] = (uint8_t)w, t[3] = (uint8_t)blank_w, t[4] = (uint8_t)(w >> 8 << 4 | blank_w >> 8);
    t[5] = (uint8_t)h, t[6] = (uint8_t)blank_h, t[7] = (uint8_t)(h >> 8 << 4 | blank_h >> 8);
    t[8] = 48, t[9] = 32, t[10] = 3 << 4 | 5;
    t[12] = (uint8_t)across, t[13] = (uint8_t)down, t[14] = (uint8_t)(across >> 8 << 4 | down >> 8), t[17] = 0x1a;
    static const char name[] = "uvm\n         ";
    for (int i = 1; i < 4; i++) d[54 + 18 * i + 3] = i == 1 ? 0xfc : 0x10;
    memcpy(d + 54 + 18 + 5, name, 13);
    uint8_t sum = 0;
    for (int i = 0; i < 127; i++) sum += d[i];
    d[127] = (uint8_t)-sum;
}

int screen_start(const screen_config *c) {
    if (picture || c->width < 640 || c->height < 480 || c->width > 4095 || c->height > 4095 || c->per_inch < 1) return -1;
    C = *c;
    notes = getenv("UVM_PCI_LOG") && atoi(getenv("UVM_PCI_LOG")) ? 300 : 0;
    for (picture_size = 16 << 20; picture_size < (uint64_t)c->width * (uint64_t)c->height * 4; picture_size *= 2);
    picture = mmap(NULL, picture_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (picture == MAP_FAILED) return picture = NULL, -1;
    describe(description, c->width, c->height, c->per_inch);
    put32(cfg, 0x11111234), put32(cfg + 8, 0x03800002), put32(cfg + 0x2c, 0x11001af4);
    writable[4] = 6, writable[0x3c] = 0xff;
    put32(writable + 0x10, (uint32_t)-picture_size), put32(writable + 0x18, -CONTROL_SIZE);
    regs[MEMORY] = (uint16_t)(picture_size >> 16);
    return 0;
}

static void config_changed(void) {
    uint64_t at = cfg[4] & 2 ? get32(cfg + 0x10) & ~15u : 0;
    if (at) at += C.bus;
    if (at == mapped_at) return;
    note("the picture lies at %#llx, the registers at %#x", (unsigned long long)at, get32(cfg + 0x18));
    if (mapped_at) C.map(picture, mapped_at, picture_size, false, false);
    mapped_at = at;
    dirty = true;
    if (at) C.map(picture, at, picture_size, true, true);
}

static uint64_t config(uint32_t at, unsigned size, bool write, uint64_t v) {
    uint64_t r = 0;
    for (unsigned i = 0; i < size && at + i < sizeof cfg; i++) {
        uint8_t *p = cfg + at + i, may = writable[at + i];
        if (write) *p = (uint8_t)((*p & ~may) | (v >> 8 * i & may));
        r |= (uint64_t)*p << 8 * i;
    }
    if (write) config_changed();
    return r;
}

static uint64_t control(uint32_t at, unsigned size, bool write, uint64_t v) {
    uint64_t r = 0;
    if (at < sizeof description) {
        if (at + size <= sizeof description) memcpy(&r, description + at, size);
        return r;
    }
    uint32_t n = (at - REGISTERS_AT) / 2;
    if (at < REGISTERS_AT || n >= sizeof regs / sizeof *regs || at & 1 || size != 2) return 0;
    if (!write) return n ? regs[n] : SCREEN_KIND;
    note("register %u is set to %#x", n, (unsigned)v);
    if (n && n != MEMORY) regs[n] = (uint16_t)v;
    if (n == LINE_WIDTH && !v) regs[n] = regs[WIDTH];
    dirty = true;
    return 0;
}

bool screen_access(uint64_t pa, unsigned size, bool write, uint64_t *value) {
    if (!picture) return false;
    uint64_t in_space = pa - (C.ecam + ((uint64_t)SCREEN_SLOT << 15));
    pthread_mutex_lock(&one);
    uint64_t in_control = pa - (get32(cfg + 0x18) & ~15u);
    bool ours = in_space < 0x8000 || (cfg[4] & 2 && in_control < CONTROL_SIZE);
    if (ours && size <= 8) {
        uint64_t v = in_space >= 0x8000 ? control((uint32_t)in_control, size, write, *value) : in_space < 0x1000 ? config((uint32_t)in_space, size, write, *value) : ~0ull;
        if (!write) *value = size == 8 ? v : v & ((1ull << 8 * size) - 1);
    }
    pthread_mutex_unlock(&one);
    return ours;
}

bool screen_touched(uint64_t pa) {
    pthread_mutex_lock(&one);
    bool ours = mapped_at && pa - mapped_at < picture_size;
    if (ours && !dirty) note("the guest draws at %#llx", (unsigned long long)(pa - mapped_at));
    if (ours && !dirty) dirty = true, C.map(picture, mapped_at, picture_size, true, true);
    pthread_mutex_unlock(&one);
    return ours;
}

bool screen_news(screen_view *v) {
    pthread_mutex_lock(&one);
    int w = regs[WIDTH], h = regs[HEIGHT], line = regs[LINE_WIDTH] > w ? regs[LINE_WIDTH] : w;
    uint64_t from = ((uint64_t)regs[TOP] * (uint64_t)line + regs[LEFT]) * 4, all = (uint64_t)line * (uint64_t)h * 4;
    bool shown = picture && mapped_at && dirty && regs[ENABLE] & 1 && regs[DEPTH] == 32 && w && h && from + all <= picture_size;
    if (shown) {
        /* Before the copy is made, so that a write during it counts as news again. */
        C.map(picture, mapped_at, picture_size, true, false);
        dirty = false;
        *v = (screen_view){picture + from, w, h, line * 4};
    }
    pthread_mutex_unlock(&one);
    return shown;
}

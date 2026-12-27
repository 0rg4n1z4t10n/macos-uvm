#include "port.h"
#include <string.h>

enum { COMMON = 1, PHY0, PHY1, FABRIC, FUSES, PORT, GLUE, LANES };
enum { CLOCKS = 0x28 };
enum { LINK_START = 0x80, EVENTS = 0x100, EVENTS_MASKED = 0x104, LINK_ERRORS = 0x148, LINK_STATE = 0x208, LINK_HISTORY = 0x210, SWITCH = 0x800, STATE = 0x804 };
enum { LINK_CAME_UP = 1u << 12 };
enum { COMMAND = 4, KIND = 0xe, BUSES = 0x18, POWER = 0x40, MESSAGES = 0x50, EXPRESS = 0x70, ERRORS = 0x100 };

static void put(uint8_t *at, uint32_t v, unsigned size) { memcpy(at, &v, size); }

void port_start(port *p) {
    memset(p->regs, 0, sizeof p->regs), memset(p->space, 0, sizeof p->space);
    p->regs[PORT][EVENTS_MASKED / 4] = ~0u;
    uint8_t *s = p->space;
    put(s, 0x100c106b, 4), put(s + 8, 0x06040001, 4), s[KIND] = 1, s[6] = 0x10, s[0x34] = POWER, s[0x3d] = 1;
    put(s + POWER, 0x00035001, 4);
    put(s + MESSAGES, 0x01807005, 4);
    put(s + EXPRESS, 0x00420010, 4), put(s + EXPRESS + 4, 0x8001, 4), put(s + EXPRESS + 12, 0x00100011 | 1 << 10, 4), put(s + EXPRESS + 0x2c, 2, 4);
    put(s + ERRORS, 0x00020001, 4);
}

static bool link_up(const port *p) { return p->regs[PORT][LINK_START / 4] & 1; }

bool port_line(const port *p) { return p->regs[PORT][EVENTS / 4] & ~p->regs[PORT][EVENTS_MASKED / 4]; }

static uint32_t reg(port *p, uint32_t block, uint32_t at, bool write, uint32_t v) {
    if (at >= sizeof p->regs[0]) return 0;
    uint32_t *r = &p->regs[block][at / 4];
    if (write) {
        if (block == PORT && at == LINK_START && v & ~*r & 1) p->regs[PORT][EVENTS / 4] |= LINK_CAME_UP;
        if (block == PORT && (at == EVENTS || at == LINK_ERRORS || at == LINK_HISTORY)) *r &= ~v;
        else *r = v;
        return 0;
    }
    if (block == COMMON && at == CLOCKS) return ~0u;
    if (block == PORT && at == LINK_STATE) return link_up(p);
    if (block == PORT && at == STATE) return p->regs[PORT][SWITCH / 4] & 1;
    if ((block == PHY0 || block == PHY1 || block == GLUE) && at % 0x4000 == 0) return (*r & ~0xcu) | (*r & 3) << 2;
    return *r;
}

static uint32_t own_space(port *p, uint32_t at, unsigned size, bool write, uint32_t v) {
    uint32_t w;
    if (at + size > sizeof p->space) return 0;
    if (write) {
        for (unsigned i = 0; i < size; i++) {
            uint32_t b = at + i;
            bool fixed = b < COMMAND || (b >= 6 && b < 0xc) || b == KIND || (b >= 0x10 && b < 0x18) || b == 0x34 || (b >= EXPRESS && b < EXPRESS + 8) || (b >= EXPRESS + 12 && b < EXPRESS + 16) ||
                         b / 2 == (EXPRESS + 0x12) / 2 || (b >= ERRORS && b < ERRORS + 0x38 && b / 4 != (ERRORS + 8) / 4 && b / 4 != (ERRORS + 12) / 4 && b / 4 != (ERRORS + 20) / 4);
            if (!fixed) p->space[b] = (uint8_t)(v >> 8 * i);
        }
        return 0;
    }
    put(p->space + EXPRESS + 0x12, link_up(p) ? 0x2011 : 0, 2);
    memcpy(&w, p->space + at, size);
    return size == 4 ? w : w & ((1u << 8 * size) - 1);
}

static uint64_t space(port *p, uint32_t at, unsigned size, bool write, uint64_t v) {
    unsigned bus = at >> 20, device = at >> 15 & 31, function = at >> 12 & 7, reg = at & 0xfff;
    const uint64_t none = size >= 8 ? ~0ull : (1ull << 8 * size) - 1;
    if (!bus && !device && !function) return size == 8 ? own_space(p, reg, 4, write, (uint32_t)v) | (uint64_t)own_space(p, reg + 4, 4, write, (uint32_t)(v >> 32)) << 32 : own_space(p, reg, size, write, (uint32_t)v);
    if (!bus || bus != p->space[BUSES + 1] || device || !link_up(p)) return none;
    if (!p->behind(PORT_INNER_SPACE + ((function + 1) << 15) + reg, size, write, &v)) return none;
    if (!write && !function && reg <= KIND && reg + size > KIND) v |= 0x80ull << 8 * (KIND - reg); /* more functions follow */
    return v & none;
}

bool port_access(port *p, uint64_t at, unsigned size, bool write, uint64_t *value) {
    if (at - PORT_SPACE < PORT_SPACE_SIZE) {
        *value = space(p, (uint32_t)(at - PORT_SPACE), size, write, *value);
        return true;
    }
    if (at - PORT_MEMORY < PORT_MEMORY_SIZE) {
        if (!p->behind(at, size, write, value)) *value = ~0ull;
        return true;
    }
    if (at - PORT_REGS >= 9 * PORT_BLOCK) return false;
    uint32_t block = (uint32_t)(at - PORT_REGS) / PORT_BLOCK, r = (uint32_t)at % PORT_BLOCK;
    if (p->note) p->note(write ? "write" : "read", block, r, (uint32_t)*value);
    uint64_t low = reg(p, block, r & ~3u, write, (uint32_t)*value);
    *value = size == 8 ? low | (uint64_t)reg(p, block, (r & ~3u) + 4, write, (uint32_t)(*value >> 32)) << 32 : low >> 8 * (r & 3);
    return true;
}
